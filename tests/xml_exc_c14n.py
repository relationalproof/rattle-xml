"""Tests for the verified W3C Exclusive Canonical XML 1.0 CLI (`//xml_exc_c14n:xml_exc_c14n`)."""
import os
from pathlib import Path
import subprocess
import unittest

from stream import run_with_write_limits

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / "bazel-bin/xml_exc_c14n/xml_exc_c14n"


def run_exc_c14n(data: bytes):
    return subprocess.run(
        [BIN],
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )


class XmlExcC14nTests(unittest.TestCase):
    def test_valid_documents_exclusive_canonicalize(self):
        cases = [
            (
                b"<?xml version='1.0' encoding='UTF-8'?><a/>",
                b"<a></a>",
            ),
            (
                # Unused xmlns:b is omitted; xmlns:a is deferred to <a:c> where visibly utilized.
                b"<r xmlns:a='urn:a' xmlns:b='urn:b'><a:c/></r>",
                b'<r><a:c xmlns:a="urn:a"></a:c></r>',
            ),
            (
                # Default namespace on prefixed root is not emitted until unprefixed child <c>.
                b"<p:r xmlns='urn:def' xmlns:p='urn:p'><c><d xmlns=''/></c></p:r>",
                b'<p:r xmlns:p="urn:p"><c xmlns="urn:def"><d xmlns=""></d></c></p:r>',
            ),
            (
                b"<?pi a?><!--c1--><r xmlns:a='urn:a' xmlns:b='urn:b'><!--c2--><c a:x='1'><![CDATA[<&>]]></c></r><!--c3--><?pi2?>",
                b'<?pi a?>\n<r><c xmlns:a="urn:a" a:x="1">&lt;&amp;&gt;</c></r>\n<?pi2?>',
            ),
            (
                "<\u8336 xmlns:unused='urn:u' \u7522='1' a='2'>\u6c34</\u8336>".encode("utf-8"),
                '<\u8336 a="2" \u7522="1">\u6c34</\u8336>'.encode("utf-8"),
            ),
        ]
        for raw, expected in cases:
            res = run_exc_c14n(raw)
            self.assertEqual(res.returncode, 0, msg=f"failed on {raw!r}")
            self.assertEqual(res.stdout, expected, msg=f"mismatch on {raw!r}")
            self.assertEqual(res.stderr, b"")

    def test_large_multi_chunk_document(self):
        # Exceeds 8192-byte read and write chunk boundaries.
        item = b"<item b='2' a='1'/>"
        count = 1500
        raw = b"<root xmlns:unused='urn:u'>" + (item * count) + b"</root>"
        expected = b"<root>" + (b'<item a="1" b="2"></item>' * count) + b"</root>"
        self.assertGreater(len(raw), 24000)
        self.assertGreater(len(expected), 30000)
        res = run_exc_c14n(raw)
        self.assertEqual(res.returncode, 0)
        self.assertEqual(res.stdout, expected)
        self.assertEqual(res.stderr, b"")

    def test_one_byte_pipe_streaming(self):
        doc = b"<r xmlns:u='urn:u' b='2' a='1'><child/></r>"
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
            res = run_exc_c14n(doc)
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
            b"<r xmlns:u='urn:u' b='2' a='1'/>", [4, 5, 100], timeout=5.0, cli=BIN
        )
        self.assertEqual(code, 0)
        self.assertEqual(stdout, b'<r a="1" b="2"></r>')
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [19, 15, 10])
        self.assertEqual(returns, [4, 5, 10])

    def test_zero_byte_write_immediate(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(
            b"<r xmlns:u='urn:u' b='2' a='1'/>", [0], timeout=5.0, cli=BIN
        )
        self.assertEqual(code, 2)
        self.assertEqual(stdout, b"")
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [19])
        self.assertEqual(returns, [0])

    def test_zero_byte_write_after_partial_write(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(
            b"<r xmlns:u='urn:u' b='2' a='1'/>", [4, 0], timeout=5.0, cli=BIN
        )
        self.assertEqual(code, 2)
        self.assertEqual(stdout, b"<r a")
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [19, 15])
        self.assertEqual(returns, [4, 0])


if __name__ == "__main__":
    unittest.main()
