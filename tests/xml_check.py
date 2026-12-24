"""Integration tests for the verified streaming XML 1.0 validator CLI."""
import os
from pathlib import Path
import subprocess
import time
import unittest

BIN = Path(__file__).resolve().parents[1] / "bazel-bin/xml_check/xml_check"


def run(data: bytes) -> subprocess.CompletedProcess:
    return subprocess.run([BIN], input=data, capture_output=True, check=False)


class XmlCheckTests(unittest.TestCase):
    def test_valid_documents(self):
        samples = [
            b"<a/>",
            b"  <!--lead--><r id='1' gt=\"a>b\">caf\xc3\xa9 &amp; &#x1F331;<![CDATA[<&>]]><?pi ok?></r> \n",
            b"\xef\xbb\xbf<?xml version='1.0' encoding='UTF-8' standalone='yes'?><?xml-stylesheet href='a.xsl'?><root/>",
            b"<n>" * 512 + b"deep" + b"</n>" * 512,
        ]
        for doc in samples:
            res = run(doc)
            self.assertEqual(res.returncode, 0, msg=f"failed on {doc[:40]!r}")
            self.assertEqual(res.stdout, b"")
            self.assertEqual(res.stderr, b"")

    def test_invalid_documents(self):
        samples = [
            b"",
            b"   \t\r\n  ",
            b"\xef\xbb",
            b"<?xml version='2.0'?><a/>",
            b"<a>",
            b"<a></b>",
            b"<a/><b/>",
            b"<a x='1' x='2'/>",
            b"<a>bad]]>text</a>",
            b"<!-- bad -- comment --><a/>",
            b"<!DOCTYPE r><a/>",
            b"<a>\x00</a>",
            b"<a>\xff</a>",
            b"  oops<a/>",
        ]
        for doc in samples:
            res = run(doc)
            self.assertEqual(res.returncode, 1, msg=f"accepted {doc!r}")
            self.assertEqual(res.stdout, b"")
            self.assertEqual(res.stderr, b"")

    def test_buffer_boundaries(self):
        for size in (8191, 8192, 8193, 16384, 32768):
            pad = b"x" * size
            valid = b"<r>" + pad + b"<b a='1>2'/>" + pad + b"</r>"
            self.assertEqual(run(valid).returncode, 0)
            invalid = b"<r>" + pad + b"</a>"
            self.assertEqual(run(invalid).returncode, 1)

    def test_one_byte_pipe_streaming(self):
        doc = (
            b"\xef\xbb\xbf<?xml version='1.0' encoding='UTF-8'?>"
            b"<!--c--><r a='1>2'>hi &amp; <![CDATA[ok]]></r>"
        )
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
        self.assertEqual(out, b"")
        self.assertEqual(err, b"")

    def test_one_byte_pipe_invalid(self):
        doc = b"<a><b></a></b>"
        proc = subprocess.Popen(
            [BIN],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        assert proc.stdin is not None
        try:
            for i in range(len(doc)):
                proc.stdin.write(doc[i : i + 1])
                proc.stdin.flush()
        except BrokenPipeError:
            pass
        try:
            proc.stdin.close()
        except BrokenPipeError:
            pass
        proc.stdin = None
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 1)
        self.assertEqual(out, b"")
        self.assertEqual(err, b"")

    def test_read_failure_returns_exit_2(self):
        fd = os.open(Path(__file__).resolve().parent, os.O_RDONLY)
        try:
            res = subprocess.run([BIN], stdin=fd, capture_output=True, check=False)
        finally:
            os.close(fd)
        self.assertEqual(res.returncode, 2)
        self.assertEqual(res.stdout, b"")
        self.assertEqual(res.stderr, b"")


if __name__ == "__main__":
    unittest.main()
