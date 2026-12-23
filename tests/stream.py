"""Black-box checks for the actual verified filter on Linux."""
import subprocess
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / "bazel-bin/cli/escape_text"


def oracle(data):
    # Replacement order matters: escape only original ampersands.
    return (data.replace(b"&", b"&amp;").replace(b"<", b"&lt;")
            .replace(b">", b"&gt;").replace(b"\r", b"&#13;"))


class StreamTests(unittest.TestCase):
    def check_filter(self, data):
        proc = subprocess.run([CLI], input=data, capture_output=True, timeout=20, check=True)
        self.assertEqual(proc.stderr, b"")
        self.assertEqual(proc.stdout, oracle(data))

    def test_all_byte_pairs(self):
        self.check_filter(b"".join(i.to_bytes(2, "big") for i in range(65536)))

    def test_boundaries(self):
        for size in (0, 1, 8191, 8192, 8193, 16383, 16384, 16385):
            with self.subTest(size=size):
                self.check_filter(b"&" * size)
                self.check_filter(b"z" * size + "🌱<&]]>\r\n".encode())

    def test_read_failure(self):
        # read(2) on a directory returns EISDIR.
        import os
        fd = os.open(".", os.O_RDONLY | os.O_DIRECTORY)
        try:
            result = subprocess.run([CLI], stdin=fd, capture_output=True, timeout=5)
        finally:
            os.close(fd)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, b"")

    def test_write_failure(self):
        with open("/dev/full", "wb") as sink:
            result = subprocess.run([CLI], input=b"xml", stdout=sink, timeout=5)
        self.assertEqual(result.returncode, 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
