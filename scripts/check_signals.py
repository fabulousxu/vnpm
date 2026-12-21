"""Foreground @npmcli/run-script signal-manager.js behavior.
Use only fixture children, signal the exact PID and clean the isolated group on failure."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import os
from pathlib import Path
import select
import shlex
import shutil
import signal
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_ls import files
from check_pkg import project
from offline_pair import pair
from test_ports import guard


def script_case(cmd,script):
    event = "preversion" if cmd.startswith("version") else "test"
    pkg = {"name":"sig","version":"1.0.0","scripts":{event:script,"posttest":"echo should-not-run > post"}}
    if " -w " in cmd:
        return Case(cmd,files=files({"":{"name":"r","workspaces":["pkg"]},"pkg":pkg}))
    return Case(cmd,files=project(pkg))


def self_signals():
    for cmd,sig in product(["run test", "test --json", "test --silent", "run test -w sig --json",
                            "version --no-git-tag-version patch"],
                           ["TERM","INT","KILL","HUP","USR2","PIPE"]):
        case = script_case(cmd,"echo before > trace; kill -"+sig+" $$")
        expected = 1 if sig=="PIPE" else -getattr(signal,"SIG"+sig)
        yield case,expected
    for cmd,code in product(["run test --json","test","test -w sig","version --no-git-tag-version patch"],
                            [1, 9, 127, 128, 129, 130, 137, 141, 143, 255]):
        yield script_case(cmd,"exit "+str(code)),code


def blocked_reader(proc,deadline):
    # READY is written by the command *before* read. A signal during the
    # transition can leave bash blocked in read with an unhandled trap.
    # Require the actual script, on our pipe, sleeping in read(0).
    # Node installs signal-manager only *after* promiseSpawn returns.
    # The thread that started this shell must also have reached its wait
    # (libuv epoll on Node, waitid on vnpm). Keep the same READY deadline.
    # The separate direct cases still signal immediately after READY.
    pipe = os.fstat(proc.stdin.fileno())
    group = Path("/proc")/str(proc.pid)/"task"
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise AssertionError(("exited before read",proc.pid,proc.returncode))
        for children in group.glob("*/children"):
            try:
                pids = children.read_text().split()
            except FileNotFoundError:
                continue  # a helper thread finished while walking task/
            for pid in pids:
                child = Path("/proc")/pid
                try:
                    fd = (child/"fd/0").stat()
                    if not os.path.samestat(pipe,fd):
                        continue
                    if "pipe_read" not in (child/"wchan").read_text():
                        continue
                    waiter = (children.parent/"wchan").read_text().strip()
                    if "ep_poll" in waiter or "epoll_wait" in waiter or waiter == "do_wait":
                        return
                except FileNotFoundError:
                    continue
        time.sleep(.001)
    raise AssertionError(("script or parent never reached the expected wait",proc.pid))


def relay(npm,binary,isolated_env,sig,code,cmd,*,direct=False):
    label = signal.Signals(sig).name[3:]
    # The shell announces readiness after installing its trap. Keep stdin
    # open until it has exited, so read blocks without races or polling.
    body = f"trap 'echo caught-{label} > caught; exit {code}' {label}; echo READY; read token; exit 81"
    if direct:
        # A second fixture retains immediate delivery after READY. The exec'd
        # Python process exits from its handler even if pause has not started.
        program = ("import os,signal\n"
                   f"def end(*_):\n with open('caught','w') as f: f.write('caught-{label}\\n')\n"
                   f" os._exit({code})\n"
                   f"signal.signal(signal.SIG{label},end)\n"
                   "os.write(1,b'READY\\n')\n"
                   "signal.pause()\n"
                   "os._exit(81)\n")
        body = "exec /usr/bin/python3 -I -c " + shlex.quote(program)
    c = script_case(cmd,body)
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        for prefix in [["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[binary]]:
            root.mkdir()
            cwd,env = fixture(c,root,isolated_env)
            with subprocess.Popen(guard([], [*prefix,*shlex.split(cmd)]),cwd=cwd,env=env,stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True) as proc:
                try:
                    deadline = time.monotonic()+20
                    if not select.select([proc.stdout],[],[],20)[0]:
                        raise AssertionError(("fixture did not become ready",cmd))
                    ready = proc.stdout.readline()
                    if ready!=b"READY\n":
                        raise AssertionError(("unexpected readiness",ready,cmd))
                    if not direct:
                        blocked_reader(proc,deadline)
                    proc.send_signal(sig)
                    proc.wait(timeout=20)
                    out,err = proc.communicate(timeout=20)
                    results.append((proc.returncode,ready+out,err,snapshot(root)))
                finally:
                    if proc.poll() is None:
                        os.killpg(proc.pid, signal.SIGKILL)
                        proc.wait()
            shutil.rmtree(root)
    a,b = results
    caught = ("file",0o644,f"caught-{label}\n".encode())
    if (a!=b or b[0]!=code or b[3].get("project/caught")!=caught
            or ("project/post" in b[3])!=(code==0)):
        raise AssertionError(("signal forwarding",cmd,sig,code,a,b))


def check_signals(npm,binary,isolated_env):
    local = list(self_signals())
    sent = list(product([signal.SIGINT,signal.SIGTERM],[0,42],["run test","test --json","run test --silent"]))

    def compare(item):
        i,(case,status) = item
        a,b = pair(npm,binary,isolated_env,case,i)
        if a!=b or a[0]!=status or any(name.endswith("/post") for name in a[3]):
            raise AssertionError((i,case,status,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local)))
        list(pool.map(lambda item: relay(npm,binary,isolated_env,*item),sent))
        list(pool.map(lambda item: relay(npm,binary,isolated_env,*item,direct=True),sent))
    print(f"Foreground signals: {len(local)} child outcomes and {len(sent)} blocked + {len(sent)} immediate signals match.")
