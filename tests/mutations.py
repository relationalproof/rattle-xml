"""Check that the verifier rejects targeted errors, without editing tracked files."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LOCAL = ROOT.parent / "rattle/rattle/build/bazel"
BAZEL = os.environ.get("BAZEL") or (str(LOCAL) if LOCAL.is_file() else "bazel")


def build(pkg, target="cli:escape_text"):
    return subprocess.run([BAZEL, "build", f"//{pkg}/{target}"], cwd=ROOT,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def parse_shard(spec):
    parts = spec.split("/", 1)
    if len(parts) != 2 or not parts[0].isdigit() or not parts[1].isdigit():
        raise SystemExit(f"Invalid --shard {spec!r}; expected I/N (1-based)")
    index, total = int(parts[0]), int(parts[1])
    if total < 1 or index < 1 or index > total:
        raise SystemExit(f"Invalid --shard {spec!r}; require 1 <= I <= N")
    return index, total


def target_for(file):
    if file.startswith("xml_check/"):
        return "xml_check:xml_check"
    if file.startswith("xml_c14n/"):
        return "xml_c14n:xml_c14n"
    if file.startswith("xml_exc_c14n/"):
        return "xml_exc_c14n:xml_exc_c14n"
    return "cli:escape_text"


def main():
    parser = argparse.ArgumentParser(description="Run proof mutation checks.")
    parser.add_argument("--shard", metavar="I/N", help="Run 1-based shard I of N.")
    parser.add_argument("--list", action="store_true", help="List selected mutation indices and exit.")
    args = parser.parse_args()

    # Put the temporary packages under this Bazel module to reuse the standard
    # library proofs. Keep the crate names unchanged for AnTT module imports.
    with tempfile.TemporaryDirectory(dir=ROOT, prefix="mutant_") as folder:
        dest = Path(folder)
        for crate in ("xml", "cli", "xml_check", "xml_c14n", "xml_exc_c14n"):
            shutil.copytree(ROOT / crate, dest / crate)
        for bin_dir in ("cli", "xml_check", "xml_c14n", "xml_exc_c14n"):
            rules = dest / bin_dir / "BUILD.bazel"
            rules.write_text(rules.read_text().replace('"//xml"', f'"//{dest.name}/xml"'))
        cases = [
            ("xml/src/canonical.rt",
             'if prefix.len() == 0 || prefix == b"xml" || has_key(rendered_bindings, prefix) {',
             'if prefix.len() == 0 || has_key(rendered_bindings, prefix) {',
             "xml/proofs/Canonical.antt", "add_exc_prefix"),
            ("xml/src/canonical.rt",
             "cur_in = top != root_idx;\n        }\n    }",
             "cur_in = top == root_idx;\n        }\n    }",
             "xml/proofs/Canonical.antt", "known.if-cur_in.cur_in"),
            ("xml/src/canonical.rt",
             "                scopes.push((i, default_ns, bindings));\n                let (opt_prefix, local) = split_qname(name)?;\n                if opt_prefix.is_none() && local == b\"xmlns\" {\n                    return None;\n                }\n                if let Some(prefix) = opt_prefix {\n                    if lookup_prefix(scopes, prefix).is_none() {\n                        return None;\n                    }\n                }\n                let decls = build_subtree_ns_decls(scopes)?;",
             "                scopes.push((nodes.len(), default_ns, bindings));\n                let (opt_prefix, local) = split_qname(name)?;\n                if opt_prefix.is_none() && local == b\"xmlns\" {\n                    return None;\n                }\n                if let Some(prefix) = opt_prefix {\n                    if lookup_prefix(scopes, prefix).is_none() {\n                        return None;\n                    }\n                }\n                let decls = build_subtree_ns_decls(scopes)?;",
             "xml/proofs/Canonical.antt", "canonicalize_subtree_node"),
            ("xml/src/lib.rt", "fn filter_text_hits(rows: &[NodeRow], mask: &[bool], hits: &[bool], negated: bool) -> Vec<bool>\n    ensures { result ≡ specs.filter_text_hits mask.now hits.now negated 0 rows.now }\n{\n    let mut out = Vec::new();\n    let mut idx: usize = 0;\n    for row in rows {\n        let _ = row;\n        let matched = bit_at(hits, idx);\n        let keep = if negated { !matched } else { matched };",
             "fn filter_text_hits(rows: &[NodeRow], mask: &[bool], hits: &[bool], negated: bool) -> Vec<bool>\n    ensures { result ≡ specs.filter_text_hits mask.now hits.now negated 0 rows.now }\n{\n    let mut out = Vec::new();\n    let mut idx: usize = 0;\n    for row in rows {\n        let _ = row;\n        let matched = bit_at(hits, idx);\n        let keep = if negated { matched } else { !matched };",
             "xml/src/lib.rt", "filter_text_hits"),
            ("xml/src/lib.rt", "let hit = bit_at(mask, idx) && !matches_ns_field(&row.4, ns, local, op, expected);",
             "let hit = bit_at(mask, idx) && matches_ns_field(&row.4, ns, local, op, expected);",
             "xml/src/lib.rt", "apply_ns_not_attr_pred"),
            ("xml/src/lib.rt", "fn apply_ns_always_pred(rows: &[NsNodeRow], mask: &[bool], keep: bool) -> Vec<bool>\n    ensures { result ≡ specs.apply_ns_always_pred mask.now keep 0 rows.now }\n{\n    let mut out = Vec::new();\n    let mut idx: usize = 0;\n    for row in rows {\n        let _ = row;\n        out.push(bit_at(mask, idx) && keep);",
             "fn apply_ns_always_pred(rows: &[NsNodeRow], mask: &[bool], keep: bool) -> Vec<bool>\n    ensures { result ≡ specs.apply_ns_always_pred mask.now keep 0 rows.now }\n{\n    let mut out = Vec::new();\n    let mut idx: usize = 0;\n    for row in rows {\n        let _ = row;\n        out.push(bit_at(mask, idx) && !keep);",
             "xml/src/lib.rt", "apply_ns_always_pred"),
            ("xml_c14n/src/main.rt",
             "    let Some((with_comments, exclusive, inclusive_prefixes)) = parse_args() else {\n        return 2;\n    };",
             "    let Some((with_comments, exclusive, inclusive_prefixes)) = parse_args() else {\n        return 0;\n    };",
             "xml_c14n/proofs/Lib.antt", "0 2"),
            ("xml_exc_c14n/src/main.rt", "Ok(false) => 1,", "Ok(false) => 0,",
             "xml_exc_c14n/proofs/Lib.antt", "ok_w.value-is"),
            ("xml_exc_c14n/src/main.rt", "write_all(&output)?;\n    Ok(true)",
             "let _ = output;\n    Ok(true)",
             "xml_exc_c14n/proofs/Lib.antt", "write_all"),
            ("xml/src/canonical.rt", "let (default_ns, bindings) = collect_decls(&row.3, &parent_default)?;\n            scopes.push((i, default_ns, bindings));",
             "let (default_ns, bindings) = collect_decls(&row.3, &parent_default)?;\n            scopes.push((nodes.len(), default_ns, bindings));",
             "xml/proofs/Canonical.antt", "scope_bounds_snoc"),
            ("xml/src/lib.rt", "let hit = bit_at(mask, idx) && !matches_field(&row.3, key, op, expected);",
             "let hit = bit_at(mask, idx) && matches_field(&row.3, key, op, expected);",
             "xml/src/lib.rt", "apply_not_attr_pred"),
            ("xml/src/lib.rt", "out.push(bit_at(mask, idx) && !bit_at(has_child, idx));",
             "out.push(bit_at(mask, idx) && bit_at(has_child, idx));",
             "xml/src/lib.rt", "filter_empty"),
            ("xml/src/lib.rt", "None => !root_seen,\n                Some(p) => p < par_seen.len() && !bit_at(&par_seen, p),",
             "None => root_seen,\n                Some(p) => p < par_seen.len() && !bit_at(&par_seen, p),",
             "xml/src/lib.rt", "apply_first_child"),
            ("xml/src/lib.rt", "let base = walk_ns_base(rows, context, first, prev, step);\n    apply_ns_predicates(rows, base, &step.3)",
             "let base = walk_ns_base(rows, context, first, prev, step);\n    base",
             "xml/src/lib.rt", "walk_ns"),
            ("xml_c14n/src/main.rt", "Ok(false) => 1,", "Ok(false) => 0,",
             "xml_c14n/proofs/Lib.antt", "ok_w.value-is"),
            ("xml_c14n/src/main.rt", "write_all(&output)?;\n    Ok(true)",
             "let _ = output;\n    Ok(true)",
             "xml_c14n/proofs/Lib.antt", "write_all"),
            ("xml/src/canonical.rt", 'append_bytes(out, b"&#xA;");', 'append_bytes(out, b"&#10;");',
             "xml/src/canonical.rt", "append_c14n_attr_byte"),
            ("xml/src/canonical.rt", "if x < y {\n                    return 0;\n                }\n                if x > y {\n                    return 2;\n                }",
             "if x < y {\n                    return 2;\n                }\n                if x > y {\n                    return 0;\n                }",
             "xml/src/canonical.rt", "bytes_cmp"),
            ("xml/src/canonical.rt", "let c = bytes_cmp(prefix.as_slice(), item.0.as_slice());\n            if c == 1 {",
             "let c = bytes_cmp(item.0.as_slice(), prefix.as_slice());\n            if c == 1 {",
             "xml/src/canonical.rt", "insert_c14n_ns"),
            ("xml/src/canonical.rt", "let decls = build_c14n_ns_decls(scopes, &parent_default, &default_ns, &bindings)?;\n            scopes.push((i, default_ns, bindings));",
             "let decls = build_c14n_ns_decls(scopes, &parent_default, &default_ns, &bindings)?;\n            scopes.push((nodes.len(), default_ns, bindings));",
             "xml/proofs/Canonical.antt", "scope_bounds_snoc"),
            ("xml/src/lib.rt", "fn apply_pos_pred(rows: &[NodeRow], mask: &[bool], target: usize) -> Vec<bool>\n    ensures {\n        result ≡ specs.apply_pos_pred mask.now target (length rows.now) 0\n            (specs.zero_counts (length rows.now)) 0 rows.now\n    }\n{\n    let limit = rows.len();\n    let mut par_c = zero_counts(limit);\n    let mut root_c: usize = 0;",
             "fn apply_pos_pred(rows: &[NodeRow], mask: &[bool], target: usize) -> Vec<bool>\n    ensures {\n        result ≡ specs.apply_pos_pred mask.now target (length rows.now) 0\n            (specs.zero_counts (length rows.now)) 0 rows.now\n    }\n{\n    let limit = rows.len();\n    let mut par_c = zero_counts(limit);\n    let mut root_c: usize = 1;",
             "xml/src/lib.rt", "apply_pos_pred"),
            ("xml/src/lib.rt", "fn scan_last(rows: &[NodeRow], mask: &[bool]) -> (Option<usize>, Vec<Option<usize>>)\n    ensures {\n        result ≡ specs.scan_last mask.now None (specs.none_indices (length rows.now)) 0 rows.now\n    }\n{\n    let mut par_last = none_indices(rows.len());\n    let mut root_last: Option<usize> = None;",
             "fn scan_last(rows: &[NodeRow], mask: &[bool]) -> (Option<usize>, Vec<Option<usize>>)\n    ensures {\n        result ≡ specs.scan_last mask.now None (specs.none_indices (length rows.now)) 0 rows.now\n    }\n{\n    let mut par_last = none_indices(rows.len());\n    let mut root_last: Option<usize> = Some(0);",
             "xml/src/lib.rt", "scan_last"),
            ("xml/src/lib.rt", "par_on[p] = if adjacent { active } else { cur || active };",
             "par_on[p] = if adjacent { cur || active } else { active };",
             "xml/src/lib.rt", "walk_sibling"),
            ("xml/src/lib.rt", "QueryAxis::NextSibling => walk_sibling(rows, context, first, prev, step, true),",
             "QueryAxis::NextSibling => walk_sibling(rows, context, first, prev, step, false),",
             "xml/src/lib.rt", "walk"),
            ("xml/src/lib.rt", "actual.split_at(actual.len() - expected.len()).1 == expected",
             "actual.split_at(actual.len() - expected.len()).0 == expected",
             "xml/src/lib.rt", "ends_with_bytes"),
            ("xml/src/lib.rt", "out.push(x || y);", "out.push(x && y);",
             "xml/src/lib.rt", "merge_masks"),
            ("xml/src/lib.rt", "let steps = compile_css(rest)?;\n                branches.push((false, steps));",
             "let steps = compile_css(rest)?;\n                let _ = steps;",
             "xml/proofs/QueryParse.antt", "compile_css_list"),
            ("xml_check/src/main.rt", "Ok(false) => 1,", "Ok(false) => 0,",
             "xml_check/proofs/Lib.antt", "ok_w.value-is"),
            ("xml/src/lib.rt",
             'if entry.0.as_slice() == prefix {\n            if entry.1.len() == 0 {',
             'if entry.0.as_slice() != prefix {\n            if entry.1.len() == 0 {',
             "xml/src/lib.rt", "lookup_ns_binding"),
            ("xml/src/lib.rt", "return Some((NsMatch::AnyNs, Vec::new(), tail));",
             "return Some((NsMatch::NoNs, Vec::new(), tail));",
             "xml/src/lib.rt", "xpath_ns_qname"),
            ("xml/src/lib.rt", "let (step, after_step) = xpath_ns_step(rest, bindings, deep)?;\n        steps.push(step);",
             "let (step, after_step) = xpath_ns_step(rest, bindings, deep)?;\n        let _ = step;",
             "xml/proofs/QueryParse.antt", "compile_xpath_ns"),
            ("xml/src/stream.rt", "else if b == b'>' || b == b'<' {", "else if b == b'>' {",
             "xml/src/stream.rt", "tag_ready"),
            ("xml/src/stream.rt", "return n + 2 < body.len();", "return n + 1 < body.len();",
             "xml/src/stream.rt", "token_ready"),
            ("xml/src/stream.rt", "return Some((ev, input.len() - tail.len(), true));",
             "return Some((ev, input.len() - tail.len(), seen));",
             "xml/proofs/Stream.antt", "known.args.seen"),
            ("xml/src/stream.rt", "self.pos += n;", "self.pos = n;",
             "xml/proofs/Stream.antt", "if-pos-len"),
            ("xml/src/lib.rt", "if !css_ident_byte(rest[0]) {", "if css_ident_byte(rest[0]) {",
             "xml/src/lib.rt", "css_ident_len"),
            ("xml/src/lib.rt", "if b == b'\\\\' || b == b'\\n' || b == b'\\r' {",
             "if b == b'/' || b == b'\\n' || b == b'\\r' {",
             "xml/src/lib.rt", "has_css_forbidden"),
            ("xml/src/lib.rt", "if rest.len() >= input.len() {\n        return None;\n    }\n    Some(((axis, name, filters), rest))",
             "if rest.len() > input.len() {\n        return None;\n    }\n    Some(((axis, name, filters), rest))",
             "xml/src/lib.rt", "query_step"),
            ("xml/src/lib.rt", "let (step, after_step) = query_step(rest, css, axis)?;\n        steps.push(step);",
             "let (step, after_step) = query_step(rest, css, axis)?;\n        let _ = step;",
             "xml/proofs/QueryParse.antt", "compile_query"),
            ("xml/src/lib.rt", "is_valid_name(input) && delimiter(input, b':').is_none()",
             "is_valid_name(input)", "xml/src/lib.rt", "is_ncname"),
            ("xml/src/lib.rt", "if !is_valid_name(prefix) || !is_ncname(local) {",
             "if !is_valid_name(prefix) {", "xml/proofs/Namespaces.antt", "split_qname"),
            ("xml/src/lib.rt",
             'if prefix == b"xml" {\n        return Some(clone_bytes(b"http://www.w3.org/XML/1998/namespace"));\n    }\n    let mut k = scopes.len();',
             'if prefix == b"xmL" {\n        return Some(clone_bytes(b"http://www.w3.org/XML/1998/namespace"));\n    }\n    let mut k = scopes.len();',
             "xml/src/lib.rt", "lookup_prefix"),
            ("xml/src/lib.rt", "if has_ns_attr(&out, &ns, local) {",
             "if !has_ns_attr(&out, &ns, local) {", "xml/proofs/Namespaces.antt", "resolve_attrs"),
            ("xml/src/lib.rt", "NsMatch::NoNs => actual.is_none(),",
             "NsMatch::NoNs => actual.is_some(),", "xml/src/lib.rt", "matches_ns"),
            ("xml/src/lib.rt", "let resolved = resolve_node(&nodes[i], i, &mut scopes)?;\n        out.push(resolved);",
             "let _ = resolve_node(&nodes[i], i, &mut scopes)?;", "xml/proofs/Namespaces.antt", "resolve_namespaces"),
            ("xml/src/lib.rt", 'append_bytes(out, b"&quot;");\n    } else if byte == b\'\\t\' {\n        append_bytes(out, b"&#9;");',
             'append_bytes(out, b"&apos;");\n    } else if byte == b\'\\t\' {\n        append_bytes(out, b"&#9;");',
             "xml/src/lib.rt", "append_attr_byte"),
            ("xml/src/lib.rt", "Ok(escape_attribute(value))", 'Ok(escape_attribute(b""))',
             "xml/proofs/Lib.antt", "attr_preserves"),
            ("xml/src/lib.rt", "name.len() > 0 && rest.len() == 0", "name.len() > 0",
             "xml/proofs/Serialize.antt", "is_valid_name"),
            ("xml/src/lib.rt", "if top == owner {\n                return true;\n            }\n        }\n        active.pop();",
             "if top != owner {\n                return true;\n            }\n        }\n        active.pop();",
             "xml/proofs/Serialize.antt", "if-top-owner"),
            ("xml/src/lib.rt", "if !root_seen {\n        return None;\n    }\n    let _ = close_until(",
             "if root_seen {\n        return None;\n    }\n    let _ = close_until(",
             "xml/proofs/Serialize.antt", "if-not-root_seen"),
            ("xml/src/lib.rt", "active.push(i);", "active.push(nodes.len());",
             "xml/proofs/Serialize.antt", "bounds_snoc"),
            ("xml/src/lib.rt", "out.push(i);", "out.push(i / 2);", "xml/src/lib.rt", "positions"),
            ("xml/src/lib.rt", "boundary = query_space(rest[0]);", "boundary = true;",
             "xml/src/lib.rt", "contains_word"),
            ("xml/src/lib.rt", "AttrOp::Equal => actual == expected", "AttrOp::Equal => actual != expected",
             "xml/src/lib.rt", "compare_value"),
            ("xml/src/lib.rt", "if !matches_field(fields,", "if matches_field(fields,",
             "xml/src/lib.rt", "matches_filters"),
            ("xml/src/lib.rt", "return i == j;", "return i != j;", "xml/src/lib.rt", "direct"),
            ("xml/src/lib.rt", "deep && bit_at(scope, i)", "bit_at(scope, i)", "xml/src/lib.rt", "reachable"),
            ("xml/src/lib.rt", "scope.push(inside);\n        hits.push(inside && matches_row(row, step));",
             "scope.push(true);\n        hits.push(inside && matches_row(row, step));", "xml/src/lib.rt", "walk"),
            ("xml/src/lib.rt",
             "walk(rows, context, first, &prev, step);\n        first = false;\n    }\n    positions(&prev)",
             "walk(rows, context, true, &prev, step);\n        first = false;\n    }\n    positions(&prev)",
             "xml/src/lib.rt", "select"),
            ("xml/src/lib.rt", 'version != b"1.0"', 'version != b"1.1"', "xml/src/lib.rt", "declaration"),
            ("xml/src/lib.rt", 'label == b"UTF-8"', 'label == b"UTF-7"', "xml/src/lib.rt", "utf8_label"),
            ("xml/src/lib.rt", 'value != b"yes"', 'value != b"YES"', "xml/src/lib.rt", "standalone"),
            ("xml/src/lib.rt", r'if input.starts_with(b"\xef\xbb\xbf") {',
             r'if input.starts_with(b"\xef\xbb\xbe") {', "xml/src/lib.rt", "document_body"),
            ("xml/src/lib.rt", 'name == b"XmL"', 'name == b"xmL"', "xml/src/lib.rt", "reserved_target"),
            ("xml/src/lib.rt", 'let n = marker(data, b"?>")?;', 'let n = marker(data, b"?>!")?;',
             "xml/src/lib.rt", "instruction_data"),
            ("xml/src/lib.rt", "ProcessingInstruction(key), parent(path)",
             "ProcessingInstruction(key), None", "xml/src/lib.rt", "document_step"),
            ("xml/src/lib.rt", "Err(input.len() - rest.len())", "Err(input.len())",
             "xml/proofs/Dom.antt", "pos"),
            ("xml/src/lib.rt", "path.push(nodes.len());", "path.push(0);", "xml/src/lib.rt", "record_tag"),
            ("xml/src/lib.rt", "owner, key, fields", "owner, key, Vec::new()", "xml/src/lib.rt", "record_tag"),
            ("xml/src/lib.rt", "ContentKind::CData => NodeKind::CDataNode",
             "ContentKind::CData => NodeKind::TextNode", "xml/src/lib.rt", "content_kind"),
            ("xml/src/lib.rt", "content_kind(kind), parent(path), value",
             "content_kind(kind), None, value", "xml/src/lib.rt", "record_content"),
            ("xml/src/lib.rt", "} else if b == b'\\r' {\n                    out.push(b'\\n');",
             "} else if b == b'\\r' {\n                    out.push(b'\\r');", "xml/src/lib.rt", "normalize"),
            ("xml/src/lib.rt", 'marker(raw, b"]]>")', 'marker(raw, b"]]<")', "xml/src/lib.rt", "text_run"),
            ("xml/src/lib.rt", 'rest.starts_with(b">")', 'rest.starts_with(b"<")', "xml/src/lib.rt", "section"),
            ("xml/src/lib.rt", "matches!(kind, ContentKind::Text)", "matches!(kind, ContentKind::CData)",
             "xml/src/lib.rt", "split_content"),
            ("xml/src/lib.rt", "key.as_slice() == name", "key.as_slice() != name", "xml/src/lib.rt", "update"),
            ("xml/src/lib.rt", "if seen && stack.len() == 0 {\n        return false;",
             "if seen && stack.len() == 1 {\n        return false;",
             "xml/src/lib.rt", "update"),
            ("xml/src/lib.rt", "return Some((tail, true));", "return Some((tail, seen));",
             "xml/src/lib.rt", "document_step"),
            ("xml/src/lib.rt", "out.push(b' ');\n                } else if b == b'\\r'",
             "out.push(b'_');\n                } else if b == b'\\r'", "xml/src/lib.rt", "normalize"),
            ("xml/src/lib.rt", "cr = b == b'\\r';", "cr = false;", "xml/src/lib.rt", "normalize"),
            ("xml/src/lib.rt", "rest[0] == quote", "rest[0] != quote", "xml/src/lib.rt", "delimiter"),
            ("xml/src/lib.rt",
             "let (&eq, rest) = skip_space(input).split_first()?;\n    if eq != b'=' {",
             "let (&eq, rest) = skip_space(input).split_first()?;\n    if eq != b':' {",
             "xml/src/lib.rt", "assignment"),
            ("xml/src/lib.rt", "entry.0.as_slice() == key", "entry.1.as_slice() == key", "xml/src/lib.rt", "has_key"),
            ("xml/src/lib.rt", "if has_key(&fields, key)", "if has_key(&fields, tail)",
             "xml/proofs/Attributes.antt", "duplicate"),
            ("xml/src/lib.rt", "c <= 0xeffff", "c <= 0xfffff", "xml/src/lib.rt", "is_name_start"),
            ("xml/src/lib.rt", "first = false;\n    }\n    input.split_at",
             "first = true;\n    }\n    input.split_at", "xml/proofs/Names.antt", "consume known"),
            ("xml/src/lib.rt", "b != b'\\r'", "b != b'\\x0b'", "xml/src/lib.rt", "skip_space"),
            ("xml/src/lib.rt", "TagKind::Empty, name", "TagKind::Start, name", "xml/src/lib.rt", "tag_end"),
            ("xml/src/lib.rt", "tag_body(true, tail)\n", "tag_body(false, tail)\n", "xml/src/lib.rt", "split_tag"),
            ("xml/src/lib.rt", "number(tail, 16)", "number(tail, 10)", "xml/src/lib.rt", "decode_char_ref"),
            ("xml/src/lib.rt", "return Some('&');", "return Some('<');", "xml/src/lib.rt", "decode_reference"),
            ("xml/src/lib.rt", "0xe000 <= c && c <= 0xfffd", "0xe000 <= c && c <= 0xfffe", "xml/src/lib.rt", "is_xml_char"),
            ("xml/src/lib.rt", "else {\n            return Some(text.len() - rest.len());",
             "else {\n            return Some(0);", "xml/proofs/Lib.antt", "reject _ _ _"),
            ("xml/src/lib.rt", "Ok(escape_text(text))", 'Ok(escape_text(b""))', "xml/proofs/Lib.antt", "escape_text"),
            ("xml/src/lib.rt", 'append_bytes(out, b"&gt;");\n    } else if byte == b\'\\r\' {\n        append_bytes(out, b"&#13;");',
             'append_bytes(out, b"&lt;");\n    } else if byte == b\'\\r\' {\n        append_bytes(out, b"&#13;");', "xml/src/lib.rt", "append_text_byte"),
            ("cli/src/main.rt", "Err(_) => 1", "Err(_) => 0", "cli/proofs/Lib.antt", "known.filter.result"),
            ("xml/proofs/Properties.antt", "38 ∷ drop 4", "38 ∷ drop 3", "xml/proofs/Properties.antt", "undo_byte"),
        ]
        if args.shard:
            shard_idx, shard_total = parse_shard(args.shard)
            indexed = [(idx, case) for idx, case in enumerate(cases) if idx % shard_total == shard_idx - 1]
        else:
            indexed = list(enumerate(cases))
        if args.list:
            print(f"Selected {len(indexed)} / {len(cases)} mutations: {[idx for idx, _ in indexed]}")
            return
        selected = [case for _, case in indexed]
        needed_targets = []
        for file, _, _, _, _ in selected:
            t = target_for(file)
            if t not in needed_targets:
                needed_targets.append(t)
        for target in needed_targets:
            baseline = build(dest.name, target)
            if baseline.returncode:
                raise SystemExit(baseline.stdout)
        for file, correct, wrong, location, goal in selected:
            path = dest / file
            original = path.read_text()
            if original.count(correct) != 1:
                raise SystemExit(f"Expected exactly one match in {file} for {correct!r}")
            path.write_text(original.replace(correct, wrong))
            target = target_for(file)
            result = build(dest.name, target)
            path.write_text(original)
            if (result.returncode != 1 or "error: " not in result.stdout or
                    f"--> {dest.name}/{location}:" not in result.stdout or goal not in result.stdout):
                raise SystemExit(f"Unexpected result for {file}: {result.stdout}")
            print(f"PASS verifier rejected {file} ({goal})")


if __name__ == "__main__":
    main()
