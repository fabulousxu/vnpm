"""Cross-process tests for libnpmexec/with-lock.js and vnpm's directory lock.
Compare raw outcomes and files after contention. The only intentional
interference is on a directory within the cache of an isolated fixture.
"""

from contextlib import contextmanager
import hashlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time

from check_cli import fixture, snapshot
from check_exec import TOOL, directory, p, pair, xcase
from test_ports import guard


def wait_for(proc,condition,description):
    deadline=time.monotonic()+12
    while not condition():
        if proc.poll() is not None:
            raise AssertionError((description,proc.returncode,proc.communicate()))
        if time.monotonic()>deadline:
            raise TimeoutError(description)
        time.sleep(.02)


@contextmanager
def started(cmd,args,cwd,env):
    with subprocess.Popen(guard([],cmd+args),cwd=cwd,env=env,stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True) as proc:
        try:
            yield proc
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid,signal.SIGKILL)
                proc.wait()


def finish(proc):
    out,err=proc.communicate(timeout=20)
    return proc.returncode,out,err


def key(root):
    return hashlib.sha512(str(root/"project/p").encode()).hexdigest()[:16]


def run(root,program,waiter,isolated_env,action):
    root.mkdir()
    home=root/"home"
    install='echo installed >> "$HOME/count"'
    if action in ("compete","replace","delete","touch"):
        install+='; while [ ! -f "$HOME/go" ]; do /usr/bin/sleep 0.02; done'
    args=["exec","--dangerously-allow-all-scripts","--","./p","ok"]
    case=directory(args,source={**p,"scripts":{"install":install}},bins={})
    cwd,env=fixture(case,root,isolated_env)
    lock=root/"cache"/"_npx"/key(root)/"concurrency.lock"
    if action=="stale":
        lock.mkdir(parents=True)
        os.utime(lock,(1,1))
    with started(program,args,cwd,env) as proc:
        if action in ("compete","replace","delete","touch"):
            wait_for(proc,(home/"count").exists,"installation did not start while locked")
            stamp=lock.stat()
            if action=="compete":
                with started(waiter,args,cwd,env) as second:
                    wait_for(proc,lambda:lock.stat().st_mtime_ns!=stamp.st_mtime_ns,"no npx lock heartbeat")
                    if second.poll() is not None or lock.stat().st_ino!=stamp.st_ino:
                        raise AssertionError(("waiter passed live lock",second.poll()))
                    (home/"go").touch()
                    outcomes=[finish(proc),finish(second)]
            else:
                if action=="touch":
                    os.utime(lock,(1,1))
                else:
                    lock.rmdir()
                    if action=="replace":
                        lock.mkdir()
                (home/"go").touch()
                code,out,err=finish(proc)
                if (code!=1 or out or b"ECOMPROMISED" not in err or b"npm notice run" in err
                        or lock.is_dir()!=(action!="delete")):
                    raise AssertionError((action,code,out,err,lock.exists()))
                return
        else:
            outcomes=[finish(proc)]
    with started(waiter,args,cwd,env) as proc:
        outcomes.append(finish(proc))
    if (lock.exists() or (home/"count").read_bytes()!=b"installed\n" or
            any(code!=0 or not out.startswith(b"local:") or b"argv:<ok>" not in out or b"me-err" not in err
                for code,out,err in outcomes)):
        raise AssertionError((action,outcomes,snapshot(root)))
    return outcomes,snapshot(root)


def lock_guards(npm,binary,isolated_env):
    for path in ["_npx","_npx/{key}","_npx/{key}/node_modules","_npx/{key}/package.json",
                 "_npx/{key}/package-lock.json","_npx/{key}/concurrency.lock"]:
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root=Path(tmp)
            name="cache/"+path.format(key=key(root))
            args=["exec","--","./p"]
            case=directory(args,links={name:str(root/"home")})
            cwd,env=fixture(case,root,isolated_env)
            before=snapshot(root)
            with started([binary],args,cwd,env) as proc:
                code,out,err=finish(proc)
            if (code!=1 or out or b"ENPXCACHE" not in err or b"refusing cache symlink" not in err or
                    before!=snapshot(root)):
                raise AssertionError((path,code,out,err,before,snapshot(root)))
    for flags in [""," --ignore-scripts"," --no"]:
        c=xcase("exec"+flags+" -- ./p",packages={"q":p},data={"project/q/x":TOOL},
                links={"project/p":"q"},bins={})
        a,b=pair(npm,binary,isolated_env,c,"guard")
        rel="project/q/x"
        if (a[0]!=0 or not a[1].startswith(b"cwd:") or a[3][rel]!=("file",0o755,TOOL.encode())
                or b[0]!=1 or b[1] or b"EINSTALL" not in b[2] or b"Unsafe install root" not in b[2]
                or b[3][rel]!=("file",0o644,TOOL.encode()) or any("node_modules" in k for k in b[3])):
            raise AssertionError((flags,a,b))
        left={k:v for k,v in a[3].items() if k!=rel and not k.startswith("cache/")}
        right={k:v for k,v in b[3].items() if k!=rel and not k.startswith("cache/")}
        if left!=right:
            raise AssertionError((flags,left,right))


def check_exec_lock(npm,binary,isolated_env):
    reference=["node","--no-global-search-paths",npm/"bin/npm-cli.js"]
    local=[binary]
    for action in ["stale","compete"]:
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            path=Path(tmp)/"fixture"
            results=[]
            for first,second in [(reference,reference),(local,local),(local,reference),(reference,local)]:
                results.append(run(path,first,second,isolated_env,action))
                shutil.rmtree(path)
            if any(out!=results[0] for out in results):
                raise AssertionError((action,results))
    for action in ["replace","delete","touch"]:
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            run(Path(tmp)/"fixture",local,local,isolated_env,action)
    lock_guards(npm,binary,isolated_env)
    print("Exec cache locks: 8 restart and contention sequences agree, 3 lost locks, 6 cache guards "
          "and 3 external bin refusals verified.")
