#!/usr/bin/env python3
"""Link the XML core into an isolated copy of the sibling RattleRuby VM."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
RATTLE = ROOT.parent / "rattle/rattle"
RR = RATTLE / "examples/rattleruby"
BAZEL = os.environ.get("BAZEL") or str(RATTLE / "build/bazel")
OUTPUT = ROOT / "build/rattleruby-xml"


def insert_before(path, anchor, addition):
    text = path.read_text()
    if text.count(anchor) != 1:
        raise SystemExit(f"Unsupported RattleRuby source layout in {path.name}")
    path.write_text(text.replace(anchor, addition + anchor))


def prepare(pkg):
    parts = ["stackcheck", "pathcheck", "src", "proofs", "specs"]
    subpkgs = ["stackcheck", "pathcheck"]
    deps = ['"@rattle//library/std"', '"//xml"', f'"//{pkg.name}/stackcheck"', f'"//{pkg.name}/pathcheck"']
    if (RR / "xml" / "BUILD.bazel").is_file():
        parts.append("xml")
        subpkgs.append("xml")
        deps.append(f'"//{pkg.name}/xml:nokogiri_builtin"')
    for part in parts:
        shutil.copytree(RR / part, pkg / part)
    for part in subpkgs:
        rules = pkg / part / "BUILD.bazel"
        rules.write_text(rules.read_text()
                         .replace('"//bazel:', '"@rattle//bazel:')
                         .replace('"//library/std"', '"@rattle//library/std"')
                         .replace('//examples/rattleruby:', f'//{pkg.name}:'))
    (pkg / "BUILD.bazel").write_text(f'''load("@rattle//bazel:rules.bzl", "rattle_binary")
rattle_binary(
    name = "rattleruby",
    fallback = False,
    deps = [{", ".join(deps)}],
)
''')
    shutil.copyfile(ROOT / "integration/rattle_xml.rt", pkg / "src/rattle_xml.rt")
    insert_before(pkg / "src/main.rt", "mod cli;", "mod rattle_xml;\n")
    insert_before(pkg / "src/vm/send.rt",
                  '        } else if implicit && name == "binding" && args.is_empty() {',
                  '''        } else if implicit && name == "__rattle_xml_parse__" && args.len() == 1 {
            f.stack.push(crate::rattle_xml::parse(heap, args[0])?);
        } else if implicit && name == "__rattle_xml_query__" && args.len() == 4 {
            f.stack.push(crate::rattle_xml::query(heap, &args)?);
        } else if implicit && name == "__rattle_xml_serialize__" && args.len() == 1 {
            f.stack.push(crate::rattle_xml::serialize(heap, args[0])?);
        } else if implicit && name == "__rattle_xml_canonicalize__" && args.len() == 2 {
            f.stack.push(crate::rattle_xml::canonicalize(heap, &args)?);
        } else if implicit && name == "__rattle_xml_canonicalize_exc__" && args.len() == 3 {
            f.stack.push(crate::rattle_xml::canonicalize_exc(heap, &args)?);
        } else if implicit && name == "__rattle_xml_canonicalize_node__" && args.len() == 3 {
            f.stack.push(crate::rattle_xml::canonicalize_node(heap, &args)?);
        } else if implicit && name == "__rattle_xml_canonicalize_exc_node__" && args.len() == 4 {
            f.stack.push(crate::rattle_xml::canonicalize_exc_node(heap, &args)?);
        } else if implicit && name == "__rattle_xml_parse_ns__" && args.len() == 1 {
            f.stack.push(crate::rattle_xml::parse_ns(heap, args[0])?);
        } else if implicit && name == "__rattle_xml_query_ns__" && args.len() == 3 {
            f.stack.push(crate::rattle_xml::query_ns(heap, &args)?);
        } else if implicit && name == "__rattle_xml_xpath_ns__" && args.len() == 4 {
            f.stack.push(crate::rattle_xml::xpath_ns(heap, &args)?);
        } else if implicit && name == "__rattle_xml_events__" && args.len() == 1 {
            f.stack.push(crate::rattle_xml::events(heap, args[0])?);
''')


def main():
    if not (RR / "src/main.rt").is_file():
        raise SystemExit(f"RattleRuby sources required at {RR}")
    with tempfile.TemporaryDirectory(prefix="xmlvm_", dir=ROOT) as tmp:
        pkg = Path(tmp)
        prepare(pkg)
        subprocess.run([BAZEL, "build", f"//{pkg.name}:rattleruby"], cwd=ROOT, check=True)
        binary = ROOT / "bazel-bin" / pkg.name / "rattleruby"
        OUTPUT.parent.mkdir(exist_ok=True)
        shutil.copy(binary, pkg / "vm")
        (pkg / "vm").replace(OUTPUT)
    print(f"Built {OUTPUT}")


if __name__ == "__main__":
    main()
