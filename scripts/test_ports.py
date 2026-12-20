"""Restrict one differential process tree to TCP connects on fixture ports.

Run as a separate child so that no policy is installed on the test runner.
Only used by tests covering a fixed HTTPS endpoint through a local CONNECT
fixture. Linux Landlock ABI 4 adds network rules (landlock.h).
"""

import ctypes
import os
import platform
import struct
import sys


def restrict(ports):
    if sys.platform != "linux" or platform.machine() not in {"x86_64", "aarch64"}:
        raise RuntimeError("Fixed endpoint tests need a Linux TCP port sandbox")
    libc = ctypes.CDLL(None, use_errno=True)

    def checked(out):
        if out == -1:
            errno = ctypes.get_errno()
            raise OSError(errno, os.strerror(errno))
        return out

    create, add_rule, restrict_self = 444, 445, 446
    if checked(libc.syscall(create, 0, 0, 1)) < 4:
        raise RuntimeError("Fixed endpoint tests need Landlock ABI 4")
    connect_tcp, net_port = 2, 2
    rules = struct.pack("=QQ", 0, connect_tcp)
    fd = checked(libc.syscall(create, rules, len(rules), 0))
    try:
        for port in ports:
            if port < 1024 or port > 65535:
                raise ValueError(port)
            rule = struct.pack("=QQ", connect_tcp, port)
            checked(libc.syscall(add_rule, fd, net_port, rule, 0))
        checked(libc.prctl(38, 1, 0, 0, 0))  # PR_SET_NO_NEW_PRIVS
        checked(libc.syscall(restrict_self, fd, 0))
    finally:
        os.close(fd)


if __name__ == "__main__":
    restrict([int(n) for n in sys.argv[1].split(",") if n])
    os.execvp(sys.argv[2], sys.argv[2:])
