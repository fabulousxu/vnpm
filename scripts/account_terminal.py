"""Drive account dialogs on controlled Linux terminals. All identities are synthetic."""
from dataclasses import replace
import os
from pathlib import Path
import pty
import resource
import select
import shlex
import shutil
import signal
import subprocess
import tempfile
import termios
import time

from check_cli import fixture, snapshot
from check_fund import viewer_case
from mock_registry import Registry
from reference import reference_command
from test_ports import guard


def account_case(cmd,files=None,**kw):
    return viewer_case(cmd,files or {},**kw)


def run(program,case,root,isolated_env,server,steps,*,tty=True,stdout_tty=True,check_restore=False,cache_log=None,decode_requests=None):
    def expand(x):
        return x.replace("{URL}",server.url).replace("{AUTH_SCOPE}",server.url[5:]) if isinstance(x,str) else x
    case=replace(case,files={k:expand(v) for k,v in case.files.items()},env={k:expand(v) for k,v in case.env.items()})
    args=shlex.split(case.args) if isinstance(case.args,str) else case.args
    root.mkdir()
    cwd,env=fixture(case,root,isolated_env)
    env.update(server.env())
    command=guard([server.server.server_port],[*program,*map(expand,args)])
    server.requests.clear()
    master,slave=pty.openpty()
    saved=termios.tcgetattr(slave)
    outputs=[bytearray() for _ in range(3)]
    try:
        start=time.time_ns()//1_000_000
        with subprocess.Popen(command,stdin=slave if tty else subprocess.PIPE,stdout=slave if stdout_tty else subprocess.PIPE,
                              stderr=subprocess.PIPE,cwd=cwd,env=env) as child:
            try:
                # Signal checks must not leave core files containing dialog input.
                resource.prlimit(child.pid,resource.RLIMIT_CORE,(0,0))
                source=master if tty else child.stdin.fileno()
                descriptors={master:0 if stdout_tty else 2,child.stderr.fileno():1}
                if not stdout_tty:
                    descriptors[child.stdout.fileno()]=0
                steps=list(steps)
                if not steps and not tty:
                    child.stdin.close()
                deadline=time.monotonic()+25
                while True:
                    if time.monotonic()>deadline:
                        raise TimeoutError((args,steps,outputs))
                    ready=select.select(list(descriptors),[],[],.02)[0]
                    if not ready and child.poll() is not None and not select.select(list(descriptors),[],[],0)[0]:
                        break
                    for fd in ready:
                        piece=os.read(fd,32768)
                        if not piece:
                            del descriptors[fd]
                        else:
                            outputs[descriptors[fd]].extend(piece)
                    if steps and outputs[0].endswith(steps[0][0]):
                        _,action=steps.pop(0)
                        if isinstance(action,signal.Signals):
                            child.send_signal(action)
                        elif callable(action):
                            action(root,child,source)
                        else:
                            os.write(source,action)
                        if not steps and not tty:
                            child.stdin.close()
                if steps:
                    raise AssertionError(("missed prompt",args,steps,outputs,child.poll()))
                code=child.wait(timeout=5)
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait()
        if check_restore and termios.tcgetattr(slave)!=saved:
            raise AssertionError(("terminal state changed",args,saved,termios.tcgetattr(slave)))
        files=snapshot(root)
        if cache_log is not None:
            from check_fetch import normalize_cache
            from reference import BIN
            raw=BIN.parent/"account-terminal-raw"/cache_log/("vnpm" if check_restore else "npm")
            files=normalize_cache(files,raw,start,time.time_ns()//1_000_000,pacote=True)
        requests=list(server.requests)
        if decode_requests:
            requests=decode_requests(requests,start,time.time_ns()//1_000_000,"vnpm" if check_restore else "npm")
        return (code,bytes(outputs[0]),bytes(outputs[1]),files,requests),bytes(outputs[2])
    finally:
        os.close(master)
        os.close(slave)


def paired(npm,binary,isolated_env,case,route,steps,*,reset=None,**kw):
    args=shlex.split(case.args) if isinstance(case.args,str) else case.args
    results=[]
    with Registry(route) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root=Path(tmp)/"fixture"
        for cmd in (reference_command(npm,args),[binary]):
            if reset:
                reset()
            results.append(run(cmd,case,root,isolated_env,server,steps,check_restore=cmd==[binary],**kw))
            shutil.rmtree(root)
    return results
