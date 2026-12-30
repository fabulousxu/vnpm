"""Install → add → commit → ls → repeat → ci → rm on the same project."""

from contextlib import nullcontext
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import fixture, snapshot
from check_fetch import normalize_cache
from check_install_cli import sample
from check_install_registry import package, route
from check_ls import files
from check_reify import install
from mock_registry import Registry, compare_results
from reference import BIN
from test_ports import guard


def capture(root, server, isolated_env, initial, cmd, steps, flags, title, label):
    """Capture a single full workflow at the shared project path."""
    root.mkdir()
    cwd,env = fixture(initial,root,isolated_env)
    before = snapshot(root)
    env.update(server.env(False))
    rows = set()
    observations = []
    for i,(command,action) in enumerate(steps):
        if action:
            action(cwd)
        server.requests.clear()
        start = time.time_ns()//1_000_000
        args = [*cmd,*shlex.split(command),*flags]
        r = subprocess.run(guard([server.server.server_port],args),cwd=cwd,env=env,
                           capture_output=True,timeout=40)
        end = time.time_ns()//1_000_000
        raw = BIN.parent/"patch-cycle-raw"/f"{title}-{i}-{label}"
        state = normalize_cache(snapshot(root),raw,start,end,known=rows,pacote=True)
        observations.append((r.returncode,r.stdout,r.stderr,state,list(server.requests)))
    shutil.rmtree(root)
    return before, observations


def observe_sequence(npm,binary,isolated_env,title,serve,initial,steps,flags,*,shared_registry=None):
    """Run both commands at one path. The caller checks the status of every step."""
    results = []
    registry = Registry(serve) if shared_registry is None else nullcontext(shared_registry)
    with registry as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        if callable(initial):
            initial = initial(server.url)
        for label,cmd in [("npm",["node","--no-global-search-paths",npm/"bin/npm-cli.js"]),("vnpm",[binary])]:
            results.append(capture(root, server, isolated_env, initial, cmd, steps, flags, title, label))
    if results[0][0] != results[1][0]:
        raise AssertionError((title,"initial project mismatch",results[0][0],results[1][0]))
    for i,(a,b) in enumerate(zip(results[0][1],results[1][1],strict=True)):
        compare_results(f"{title} step {i} {steps[i][0]}",a,b)
    return results[1]


def sequence(npm,binary,isolated_env,title,serve,initial,steps):
    _,observations = observe_sequence(npm,binary,isolated_env,title,serve,initial,steps,
                                      ["--json","--ignore-scripts","--no-audit"])
    for i,a in enumerate(observations):
        if a[0]:
            raise AssertionError((title,i,"cycle failed",a[:3]))
    return observations


def edit(cwd):
    (cwd/"edit/test").write_bytes(b"edited\t\n")
    (cwd/"edit/new").write_text("new")
    (cwd/"edit/bin.js").unlink()


def check_patch_cycle(npm,binary,isolated_env):
    for i,name in enumerate(["p","@s/p"]):
        pkg = package(name)
        initial = install("i",files({"":{**sample()[0],"dependencies":{name:"^1"}}}))
        steps = [("i",None),("patch "+name+" --edit-dir=edit",None),("patch commit edit",edit),
                 ("patch ls",None),("i",None),("ci",None),("patch rm "+name,None),("patch ls",None)]
        obs = sequence(npm,binary,isolated_env,str(i),route(pkg),initial,steps)
        base = "project/node_modules/"+name+"/"
        for _,_,_,state,_ in obs[2:6]:
            if state[base+"test"][2]!=b"edited\t\n" or state[base+"new"][2]!=b"new" or base+"bin.js" in state:
                raise AssertionError(("patch not retained",state))
        for _,_,_,state,_ in obs[6:]:
            if state[base+"test"][2]!=b"ok" or base+"new" in state or base+"bin.js" not in state:
                raise AssertionError(("patch not removed",state))
        if b"(1 node)" not in obs[3][1] or obs[7][1]:
            raise AssertionError(("wrong selector counts",obs[3][1],obs[7][1]))
    print("Patch lifecycle: 16 consecutive steps match, including reinstall, ci and rm.")
