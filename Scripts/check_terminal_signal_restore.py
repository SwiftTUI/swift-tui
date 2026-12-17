"""Exercise the primary CLI and attach client with the parent's PTY file description."""

from contextlib import contextmanager
import fcntl
import os
import pty
import select
import signal
import struct
import subprocess
import sys
import termios
import time


class Session:
    def __init__(self, process, master, slave):
        self.process = process
        self.master = master
        self.slave = slave
        self.output = b""
        self.answered_kitty = False

    def read(self, timeout):
        if not select.select([self.master], [], [], timeout)[0]:
            return False
        self.output += os.read(self.master, 16384)
        if not self.answered_kitty and b"\x1b[?u" in self.output:
            os.write(self.master, b"\x1b[?1u\x1b[?1;2c")
            self.answered_kitty = True
        return True

    def wait_for(self, marker):
        deadline = time.monotonic() + 15
        while marker not in self.output and time.monotonic() < deadline:
            self.read(0.1)
            if self.process.poll() is not None:
                break
        assert marker in self.output, (marker, self.output)


@contextmanager
def session(arguments=(), *, signal_name, trap=False):
    master, slave = pty.openpty()
    try:
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 25, 90, 0, 0))
        original = termios.tcgetattr(slave)
        flags = fcntl.fcntl(slave, fcntl.F_GETFL)
        with subprocess.Popen(
            [sys.argv[1], *arguments], stdin=slave, stdout=slave, stderr=slave,
            env={"PATH": os.environ["PATH"], "LANG": "en_US.UTF-8", "TERM": "xterm-256color", "SWIFTTUI_COMPANION": "0",
                 "SWIFTTUI_KITTY_KEYBOARD": "1", "SWIFTTUI_FIXTURE_TRAP": "1" if trap else "0", "SWIFT_BACKTRACE": "disable"},
        ) as process:
            child = Session(process, master, slave)
            try:
                yield child
                restored = termios.tcgetattr(slave)
                # Darwin can set PENDIN on a raw-to-canonical transition. It is
                # transient kernel state indicating that queued input needs replay.
                restored[3] &= ~termios.PENDIN
                original[3] &= ~termios.PENDIN
                assert restored == original, (signal_name, arguments, original, restored)
                restored_flags = fcntl.fcntl(slave, fcntl.F_GETFL)
                assert (restored_flags & os.O_NONBLOCK) == (flags & os.O_NONBLOCK), (
                    signal_name, arguments, "O_NONBLOCK leaked", flags, restored_flags
                )
            finally:
                if process.poll() is None:
                    process.kill()
                process.wait(timeout=5)
    finally:
        os.close(slave)
        os.close(master)


def interrupt(child, marker, sig):
    kitty_push = b"\x1b[>5u"  # Disambiguate escape codes and report alternate keys.
    child.wait_for(marker if sig is not None else kitty_push)
    if sig is not None:
        assert not (termios.tcgetattr(child.slave)[3] & termios.ICANON)
    assert kitty_push in child.output, child.output
    if sig is not None:
        child.process.send_signal(sig)
    status = child.process.wait(timeout=10)
    while child.read(0):
        pass
    if sig in (signal.SIGABRT, None):
        assert status in (-signal.SIGABRT, -signal.SIGILL, -signal.SIGTRAP), (status, child.output)
    else:
        assert status == 0, (status, child.output)
    pop = child.output.rfind(b"\x1b[<u")
    leave = child.output.rfind(b"\x1b[?1049l")
    assert 0 <= pop < leave, child.output
    assert b"\x1b[?2004l" in child.output[pop:leave], child.output


if __name__ == "__main__":
    for sig in (signal.SIGABRT, None, signal.SIGHUP, signal.SIGQUIT):
        with session(signal_name=sig.name if sig else "Swift trap", trap=sig is None) as primary:
            interrupt(primary, b"ENTRYPOINTOK", sig)

    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT, signal.SIGABRT):
        with session(signal_name="SIGHUP after attach") as primary:
            primary.wait_for(b"ENTRYPOINTOK")
            with session(
                ["attach", "signal-test", "--pid", str(primary.process.pid)], signal_name=sig.name
            ) as attached:
                interrupt(attached, b"ATTACHREADY", sig)
            interrupt(primary, b"ENTRYPOINTOK", signal.SIGHUP)
