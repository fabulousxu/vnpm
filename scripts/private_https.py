"""Local fixtures for a TLS server with a fixed upstream host and port."""

import os
from pathlib import Path
import re
import socket
import sys

from upstream_registry import require_loopback


# Bind mounts never propagate out of this new user/mount/network namespace.
# Only the listening socket survives dropping the namespace capabilities.
ENTER = """
import os, socket, subprocess, sys
from pathlib import Path
import tempfile
if [name for _, name in socket.if_nameindex()] != ['lo']:
    raise RuntimeError('expected isolated network')
subprocess.run(['/usr/sbin/ip','link','set','lo','up'], check=True)
with tempfile.TemporaryDirectory() as td:
    for name, text in [('hosts', '127.0.0.1 localhost HOSTS\\n::1 localhost\\n'),
                       ('nsswitch.conf', 'passwd: files\\ngroup: files\\nhosts: files\\nservices: files\\n')]:
        src = Path(td)/name
        src.write_text(text)
        src.chmod(0o444)
        subprocess.run(['/usr/bin/mount','-n','-i','--bind',src,Path('/etc',name).resolve()],check=True)
sock = socket.socket()
sock.bind(('127.0.0.1',443))
sock.set_inheritable(True)
os.environ['FD_NAME'] = str(sock.fileno())
os.execv('/usr/bin/setpriv', ['setpriv','--inh-caps=-all','--ambient-caps=-all',
    '--bounding-set=-all','--',sys.executable,*sys.argv[1:]])
"""


def isolate(hosts, fd_name):
    if not hosts or any(not re.fullmatch(r"[a-z0-9.-]+", h) for h in hosts):
        raise ValueError("invalid fixture host")
    if not re.fullmatch(r"VNPM_[A-Z]+_FD", fd_name):
        raise ValueError("invalid fixture variable")
    program = ENTER.replace("HOSTS", " ".join(hosts)).replace("FD_NAME", fd_name)
    if fd_name not in os.environ:
        os.execv("/usr/bin/unshare", ["unshare", "--mount", "--propagation", "private", "--user",
                 "--map-current-user", "--keep-caps", "--net", "--", sys.executable, "-I", "-c", program,
                 str(Path(sys.argv[0]).resolve()), *sys.argv[1:]])
    require_loopback()
    for host in hosts:
        if {x[4][0] for x in socket.getaddrinfo(host, 443)} != {"127.0.0.1"}:
            raise RuntimeError(f"unexpected fixture DNS result {host}")
    caps = {"CapEff", "CapPrm", "CapAmb", "CapBnd"}
    found = [int(line.split()[1],16) for line in Path("/proc/self/status").read_text().splitlines()
             if line.split(":")[0] in caps]
    if found != [0]*len(caps):
        raise RuntimeError("fixture children must not retain capabilities")
