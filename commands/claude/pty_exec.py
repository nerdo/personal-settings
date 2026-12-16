#!/usr/bin/env python3
"""Run a command in a PTY, bridging stdin/stdout/stderr.

Used inside `secretspec run` so an interactive child sees a terminal while
SecretSpec still filters its stdout/stderr. Exits with the child's status.
"""
import fcntl
import os
import pty
import select
import signal
import sys
import termios
import tty


def main() -> None:
    argv = sys.argv[1:]
    if not argv:
        sys.exit(2)

    size = None
    if os.isatty(0):
        try:
            size = fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8)
        except OSError:
            size = None
        orig = termios.tcgetattr(0)
        tty.setraw(0)
    else:
        orig = None

    pid, master = pty.fork()
    if pid == 0:
        if size is not None:
            try:
                fcntl.ioctl(0, termios.TIOCSWINSZ, size)
            except OSError:
                pass
        os.execvp(argv[0], argv)

    def set_size(_signum=None, _frame=None) -> None:
        if os.isatty(0):
            try:
                sz = fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8)
                fcntl.ioctl(master, termios.TIOCSWINSZ, sz)
            except OSError:
                pass

    signal.signal(signal.SIGWINCH, set_size)
    set_size()
    stdin_open = True
    status = 1
    try:
        while True:
            rlist = [master] + ([0] if stdin_open else [])
            try:
                readable, _, _ = select.select(rlist, [], [])
            except InterruptedError:
                continue
            if 0 in readable:
                try:
                    data = os.read(0, 65536)
                except OSError:
                    data = b""
                if not data:
                    stdin_open = False
                else:
                    os.write(master, data)
            if master in readable:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    data = b""
                if not data:
                    break
                os.write(1, data)
    finally:
        if orig is not None:
            try:
                termios.tcsetattr(0, termios.TCSADRAIN, orig)
            except OSError:
                pass
        try:
            _, status = os.waitpid(pid, 0)
        except ChildProcessError:
            pass
    if os.WIFEXITED(status):
        sys.exit(os.WEXITSTATUS(status))
    if os.WIFSIGNALED(status):
        sys.exit(128 + os.WTERMSIG(status))
    sys.exit(1)


if __name__ == "__main__":
    main()
