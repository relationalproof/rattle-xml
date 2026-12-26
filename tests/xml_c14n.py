"""Tests for the verified W3C Canonical XML 1.0 CLI (`//xml_c14n:xml_c14n`)."""
import os
from pathlib import Path
import subprocess
import unittest

from stream import run_with_write_limits

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / "bazel-bin/xml_c14n/xml_c14n"


def run_c14n(data: bytes, *flags: str):
    return subprocess.run(
        [BIN, *flags],
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )


class XmlC14nTests(unittest.TestCase):
    def test_valid_documents_canonicalize(self):
        cases = [
            (
                b"<?xml version='1.0' encoding='UTF-8'?><a/>",
                b"<a></a>",
            ),
            (
                b"<r xmlns:a='urn:2' xmlns:b='urn:1' a:k='1' b:k='2' z='3' a='4'/>",
                b'<r xmlns:a="urn:2" xmlns:b="urn:1" a="4" z="3" b:k="2" a:k="1"></r>',
            ),
            (
                b"<r xmlns='urn:def' xmlns:x='urn:x'><c xmlns='urn:def' xmlns:x='urn:x'><d xmlns=''/></c></r>",
                b'<r xmlns="urn:def" xmlns:x="urn:x"><c><d xmlns=""></d></c></r>',
            ),
            (
                b"<?pi a?><!--c1--><r><!--c2--><![CDATA[<&>]]></r><!--c3--><?pi2?>",
                b"<?pi a?>\n<r>&lt;&amp;&gt;</r>\n<?pi2?>",
            ),
            (
                "<\u8336 \u7522='1' a='2'>\u6c34</\u8336>".encode("utf-8"),
                '<\u8336 a="2" \u7522="1">\u6c34</\u8336>'.encode("utf-8"),
            ),
        ]
        for raw, expected in cases:
            res = run_c14n(raw)
            self.assertEqual(res.returncode, 0, msg=f"failed on {raw!r}")
            self.assertEqual(res.stdout, expected, msg=f"mismatch on {raw!r}")
            self.assertEqual(res.stderr, b"")

    def test_large_multi_chunk_document(self):
        # Exceeds 8192-byte read and write chunk boundaries.
        item = b"<item b='2' a='1'/>"
        count = 1500
        raw = b"<root>" + (item * count) + b"</root>"
        expected = b"<root>" + (b'<item a="1" b="2"></item>' * count) + b"</root>"
        self.assertGreater(len(raw), 24000)
        self.assertGreater(len(expected), 30000)
        res = run_c14n(raw)
        self.assertEqual(res.returncode, 0)
        self.assertEqual(res.stdout, expected)
        self.assertEqual(res.stderr, b"")

    def test_one_byte_pipe_streaming(self):
        doc = b"<r b='2' a='1'><child/></r>"
        expected = b'<r a="1" b="2"><child></child></r>'
        proc = subprocess.Popen(
            [BIN],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        assert proc.stdin is not None
        for i in range(len(doc)):
            proc.stdin.write(doc[i : i + 1])
            proc.stdin.flush()
        proc.stdin.close()
        proc.stdin = None
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(out, expected)
        self.assertEqual(err, b"")

    def test_invalid_xml_and_namespaces_return_exit_1_with_empty_stdout(self):
        invalid_docs = [
            b"",
            b"<a></b>",
            b"<a/><b/>",
            b"<a:b/>",
            b"<r xmlns:p='urn:1' xmlns:q='urn:1' p:k='1' q:k='2'/>",
            b"<?a:b x?><r/>",
            b"<a>\x00</a>",
        ]
        for doc in invalid_docs:
            res = run_c14n(doc)
            self.assertEqual(res.returncode, 1, msg=f"expected exit 1 on {doc!r}")
            self.assertEqual(res.stdout, b"", msg=f"unexpected stdout on {doc!r}")
            self.assertEqual(res.stderr, b"")

    def test_read_failure_returns_exit_2(self):
        fd = os.open(Path(__file__).resolve().parent, os.O_RDONLY)
        try:
            res = subprocess.run(
                [BIN],
                stdin=fd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                check=False,
            )
        finally:
            os.close(fd)
        self.assertEqual(res.returncode, 2)
        self.assertEqual(res.stdout, b"")
        self.assertEqual(res.stderr, b"")

    def test_write_failure_returns_exit_2(self):
        full = Path("/dev/full")
        if not full.exists():
            self.skipTest("/dev/full not available")
        with full.open("wb") as sink:
            res = subprocess.run(
                [BIN],
                input=b"<a/>",
                stdout=sink,
                stderr=subprocess.PIPE,
                check=False,
            )
        self.assertEqual(res.returncode, 2)
        self.assertEqual(res.stderr, b"")

    def test_short_writes_complete_cleanly(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(
            b"<r b='2' a='1'/>", [4, 5, 100], timeout=5.0, cli=BIN
        )
        self.assertEqual(code, 0)
        self.assertEqual(stdout, b'<r a="1" b="2"></r>')
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [19, 15, 10])
        self.assertEqual(returns, [4, 5, 10])

    def test_zero_byte_write_immediate(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(
            b"<r b='2' a='1'/>", [0], timeout=5.0, cli=BIN
        )
        self.assertEqual(code, 2)
        self.assertEqual(stdout, b"")
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [19])
        self.assertEqual(returns, [0])

    def test_zero_byte_write_after_partial_write(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(
            b"<r b='2' a='1'/>", [4, 0], timeout=5.0, cli=BIN
        )
        self.assertEqual(code, 2)
        self.assertEqual(stdout, b"<r a")
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [19, 15])
        self.assertEqual(returns, [4, 0])

    def test_with_comments_flags(self):
        doc = b"<?pi a?><!--c1--><r><!--c2--><a/></r><!--c3-->"
        stripped = b"<?pi a?>\n<r><a></a></r>"
        kept = b"<?pi a?>\n<!--c1-->\n<r><!--c2--><a></a></r>\n<!--c3-->"

        res_default = run_c14n(doc)
        self.assertEqual(res_default.returncode, 0)
        self.assertEqual(res_default.stdout, stripped)
        self.assertEqual(res_default.stderr, b"")

        for flag in ("--with-comments", "-c"):
            res = run_c14n(doc, flag)
            self.assertEqual(res.returncode, 0, msg=f"failed with {flag}")
            self.assertEqual(res.stdout, kept, msg=f"mismatch with {flag}")
            self.assertEqual(res.stderr, b"")

    def test_exclusive_and_inclusive_prefix_flags(self):
        doc = b"<r xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b'><!--c--><a:x xmlns='' b:k='1'><child/></a:x></r>"
        exc_plain = b'<r xmlns="urn:def"><a:x xmlns:a="urn:a" xmlns:b="urn:b" b:k="1"><child xmlns=""></child></a:x></r>'
        exc_comments = b'<r xmlns="urn:def"><!--c--><a:x xmlns:a="urn:a" xmlns:b="urn:b" b:k="1"><child xmlns=""></child></a:x></r>'
        doc_inc = b"<r xmlns='urn:def' xmlns:a='urn:a' xmlns:b='urn:b'><a:x xmlns=''><child/></a:x></r>"
        exc_b_def = b'<r xmlns="urn:def" xmlns:b="urn:b"><a:x xmlns="" xmlns:a="urn:a"><child></child></a:x></r>'

        for flag in ("--exclusive", "-e"):
            res = run_c14n(doc, flag)
            self.assertEqual(res.returncode, 0, msg=f"failed with {flag}")
            self.assertEqual(res.stdout, exc_plain, msg=f"mismatch with {flag}")
            self.assertEqual(res.stderr, b"")

        for flags in (("--exclusive", "--with-comments"), ("-e", "-c")):
            res = run_c14n(doc, *flags)
            self.assertEqual(res.returncode, 0, msg=f"failed with {flags}")
            self.assertEqual(res.stdout, exc_comments, msg=f"mismatch with {flags}")
            self.assertEqual(res.stderr, b"")

        for flags in (
            ("--exclusive", "--inclusive-prefix", "b", "--inclusive-prefix", "#default"),
            ("-e", "-p", "b", "-p", "#default"),
        ):
            res = run_c14n(doc_inc, *flags)
            self.assertEqual(res.returncode, 0, msg=f"failed with {flags}")
            self.assertEqual(res.stdout, exc_b_def, msg=f"mismatch with {flags}")
            self.assertEqual(res.stderr, b"")

    def test_invalid_cli_args_return_exit_2_without_output(self):
        bad_invocations = [
            ("--bogus",),
            ("positional",),
            ("-p",),
            ("--inclusive-prefix",),
            ("-e", "-p"),
            ("--exclusive", "--inclusive-prefix"),
            ("-p", "b"),
            ("--inclusive-prefix", "b"),
            ("-c", "-p", "b"),
        ]
        for flags in bad_invocations:
            res = run_c14n(b"<r/>", *flags)
            self.assertEqual(res.returncode, 2, msg=f"expected exit 2 for {flags}")
            self.assertEqual(res.stdout, b"", msg=f"unexpected stdout for {flags}")
            self.assertEqual(res.stderr, b"", msg=f"unexpected stderr for {flags}")


if __name__ == "__main__":
    unittest.main()
