"""Black-box checks for the actual verified filter on Linux."""
import ctypes
import os
import platform
import signal
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / "bazel-bin/cli/escape_text"

SYS_WRITE = 1
PTRACE_TRACEME = 0
PTRACE_GETREGS = 12
PTRACE_SETREGS = 13
PTRACE_SYSCALL = 24
PTRACE_SETOPTIONS = 0x4200
PTRACE_O_TRACESYSGOOD = 0x00000001
PTRACE_O_EXITKILL = 0x00100000


class UserRegsStruct(ctypes.Structure):
    _fields_ = [
        ("r15", ctypes.c_ulonglong),
        ("r14", ctypes.c_ulonglong),
        ("r13", ctypes.c_ulonglong),
        ("r12", ctypes.c_ulonglong),
        ("rbp", ctypes.c_ulonglong),
        ("rbx", ctypes.c_ulonglong),
        ("r11", ctypes.c_ulonglong),
        ("r10", ctypes.c_ulonglong),
        ("r9", ctypes.c_ulonglong),
        ("r8", ctypes.c_ulonglong),
        ("rax", ctypes.c_ulonglong),
        ("rcx", ctypes.c_ulonglong),
        ("rdx", ctypes.c_ulonglong),
        ("rsi", ctypes.c_ulonglong),
        ("rdi", ctypes.c_ulonglong),
        ("orig_rax", ctypes.c_ulonglong),
        ("rip", ctypes.c_ulonglong),
        ("cs", ctypes.c_ulonglong),
        ("eflags", ctypes.c_ulonglong),
        ("rsp", ctypes.c_ulonglong),
        ("ss", ctypes.c_ulonglong),
        ("fs_base", ctypes.c_ulonglong),
        ("gs_base", ctypes.c_ulonglong),
        ("ds", ctypes.c_ulonglong),
        ("es", ctypes.c_ulonglong),
        ("fs", ctypes.c_ulonglong),
        ("gs", ctypes.c_ulonglong),
    ]


_LIBC = ctypes.CDLL("libc.so.6", use_errno=True)
_LIBC.ptrace.argtypes = [ctypes.c_ulong, ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p]
_LIBC.ptrace.restype = ctypes.c_long


def _ptrace(request, pid, addr=0, data=0):
    ctypes.set_errno(0)
    res = _LIBC.ptrace(request, pid, addr, data)
    if res == -1:
        err = ctypes.get_errno()
        if err != 0:
            raise OSError(err, os.strerror(err))
    return res


def run_with_write_limits(data, write_limits, timeout=5.0, cli=CLI):
    """Run a verified CLI under ptrace, clamping each nonempty stdout write(2) count."""
    if platform.machine() != "x86_64":
        raise unittest.SkipTest("ptrace register layout requires x86_64 Linux")

    with tempfile.TemporaryFile() as stdin_f, \
            tempfile.TemporaryFile() as stdout_f, \
            tempfile.TemporaryFile() as stderr_f:
        stdin_f.write(data)
        stdin_f.flush()
        stdin_f.seek(0)

        pid = os.fork()
        if pid == 0:
            try:
                os.dup2(stdin_f.fileno(), 0)
                os.dup2(stdout_f.fileno(), 1)
                os.dup2(stderr_f.fileno(), 2)
                _ptrace(PTRACE_TRACEME, 0)
                os.execv(str(cli), [str(cli)])
            except BaseException:
                os._exit(127)

        timed_out = [False]
        reaped = [False]

        def kill_child():
            timed_out[0] = True
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass

        timer = threading.Timer(timeout, kill_child)
        timer.start()

        observed_counts = []
        observed_returns = []
        returncode = None
        try:
            _, status = os.waitpid(pid, 0)
            if os.WIFEXITED(status) or os.WIFSIGNALED(status):
                reaped[0] = True
                raise AssertionError(f"child terminated before exec stop: status={status}")
            _ptrace(PTRACE_SETOPTIONS, pid, 0, PTRACE_O_TRACESYSGOOD | PTRACE_O_EXITKILL)

            in_syscall = False
            tracking_write = False
            regs = UserRegsStruct()
            sig_to_deliver = 0

            while True:
                _ptrace(PTRACE_SYSCALL, pid, 0, sig_to_deliver)
                sig_to_deliver = 0
                _, status = os.waitpid(pid, 0)
                if os.WIFEXITED(status):
                    reaped[0] = True
                    returncode = os.WEXITSTATUS(status)
                    break
                if os.WIFSIGNALED(status):
                    reaped[0] = True
                    if timed_out[0]:
                        raise TimeoutError(
                            f"CLI timed out after {timeout}s (writes={len(observed_counts)})"
                        )
                    raise AssertionError(f"child killed by signal {os.WTERMSIG(status)}")
                if not os.WIFSTOPPED(status):
                    continue

                stop_sig = os.WSTOPSIG(status)
                if stop_sig != (signal.SIGTRAP | 0x80):
                    sig_to_deliver = stop_sig
                    continue

                in_syscall = not in_syscall
                _ptrace(PTRACE_GETREGS, pid, 0, ctypes.byref(regs))
                if in_syscall:
                    if regs.orig_rax == SYS_WRITE and regs.rdi == 1 and regs.rdx > 0:
                        idx = len(observed_counts)
                        observed_counts.append(regs.rdx)
                        limit = write_limits[idx] if idx < len(write_limits) else 0
                        if limit < regs.rdx:
                            regs.rdx = limit
                            _ptrace(PTRACE_SETREGS, pid, 0, ctypes.byref(regs))
                        tracking_write = True
                    else:
                        tracking_write = False
                elif tracking_write:
                    observed_returns.append(ctypes.c_longlong(regs.rax).value)
                    tracking_write = False
        finally:
            timer.cancel()
            timer.join()
            if not reaped[0]:
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                try:
                    os.waitpid(pid, 0)
                except ChildProcessError:
                    pass

        stdout_f.seek(0)
        stderr_f.seek(0)
        return returncode, stdout_f.read(), stderr_f.read(), observed_counts, observed_returns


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

    def test_zero_byte_write_immediate(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(b"a&b", [0], timeout=5.0)
        self.assertEqual(code, 1)
        self.assertEqual(stdout, b"")
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [7])
        self.assertEqual(returns, [0])

    def test_zero_byte_write_after_partial_write(self):
        code, stdout, stderr, counts, returns = run_with_write_limits(b"a&b", [3, 0], timeout=5.0)
        self.assertEqual(code, 1)
        self.assertEqual(stdout, b"a&a")
        self.assertEqual(stderr, b"")
        self.assertEqual(counts, [7, 4])
        self.assertEqual(returns, [3, 0])


if __name__ == "__main__":
    unittest.main(verbosity=2)
