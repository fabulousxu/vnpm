"""Compare consecutive install, display, extension change, rejection and ci."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import fixture,snapshot,worker_count
from check_fetch import normalize_cache
from check_module_install import command,initial,module,add,nothing,sri,cjs,esm
from mock_registry import compare_results
from reference import BIN
from test_ports import guard


def steps(fmt,layout):
    inert = module(nothing,fmt)
    restore = module(add,fmt)
    flags = " --install-strategy="+layout
    yield "i"+flags,None,0
    yield "i"+flags,False,0
    yield "ci"+flags,False,0
    yield "i"+flags,restore,0
    yield "i"+flags,False,0
    yield "ci"+flags,False,0
    # In a linked installation the real slots are links to store packages.
    # ls rejects the file: archive edges on disk but accepts the logical lock.
    yield "ls -a"+flags,False,1 if layout=="linked" else 0
    yield "ls -a --package-lock-only"+flags,False,0
    yield "explain b"+flags,False,0
    yield "query '*'"+flags,False,0
    yield "ci"+flags,inert,1
    yield "i --ignore-extension"+flags,False,0
    yield "ci --ignore-scripts"+flags,False,1
    yield "i"+flags,False,0
    yield "ci"+flags,False,0
    yield "i --package-lock-only"+flags,restore,0
    yield "ci"+flags,False,0
    yield "ci"+flags,None,1
    yield "i"+flags,False,0
    yield "ci"+flags,False,0


def run(npm,binary,isolated_env,fmt,layout):
    cases = list(steps(fmt,layout))
    name = fmt+"-"+layout
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp)/"fixture"
        for label,exe in [("npm",["node","--no-global-search-paths",npm/"bin/npm-cli.js"]),("vnpm",[binary])]:
            root.mkdir()
            seed = command("i",initial(None))
            cwd,env = fixture(seed,root,isolated_env)
            obs,known = [],set()
            file = root / (cjs if fmt=="cjs" else esm)
            for i,(cmd,source,_) in enumerate(cases):
                if source is None:
                    file.unlink(missing_ok=True)
                elif source is not False:
                    file.write_text(source)
                before = snapshot(root)
                start = time.time_ns()//1_000_000
                args = shlex.split(cmd)+["--json","--no-audit"]
                proc = subprocess.run(guard([], [*exe,*args]),cwd=cwd,env=env,capture_output=True,timeout=40)
                end = time.time_ns()//1_000_000
                after = snapshot(root)
                if args[0]=="ci" and (after["project/package-lock.json"]!=before["project/package-lock.json"]
                        or (proc.returncode and before!=after)):
                    raise AssertionError(("ci wrote metadata or cleaned before validation",name,i,label,proc))
                if cmd == "ls -a --install-strategy=linked":
                    targets = list((cwd/"node_modules/.store").glob("a@1.0.0-*/node_modules/b"))
                    if len(targets)!=1:
                        raise AssertionError(("linked dependency targets",targets))
                    problems = [f"invalid: a@1.0.0 {cwd}/node_modules/a", f"invalid: b@2.0.0 {targets[0]}"]
                    if json.loads(proc.stdout)["problems"] != problems or b"ELSPROBLEMS" not in proc.stderr:
                        raise AssertionError(("unreported invalid linked archive edges",proc))
                state = normalize_cache(after,BIN.parent/"module-cycle-raw"/f"{name}-{i}-{label}",start,end,
                                        known=known,pacote=True)
                obs.append((proc.returncode,proc.stdout,proc.stderr,state,[]))
            results.append(obs)
            shutil.rmtree(root)
    return results


def check_module_cycle(npm,binary,isolated_env):
    def compare(item):
        fmt,layout = item
        ref,actual = run(npm,binary,isolated_env,*item)
        for i,(a,b,step) in enumerate(zip(ref,actual,steps(*item),strict=True)):
            cmd,_,code = step
            compare_results(f"extension history {fmt} {layout} {i} {cmd}",a,b)
            if a[0] != code:
                raise AssertionError(("unexpected reference status",fmt,layout,i,a[:3]))
            lock = json.loads(b[3]["project/package-lock.json"][2])
            entries = lock["packages"]
            if i in [3,4,5,10,11,12,15,16,17]:
                if (entries[""].get("npmExtensionHash") != sri(module(add,fmt),fmt) or
                        entries["node_modules/a"].get("npmExtensionApplied") != {
                            "extensionPoint":"transformManifest","dependencies":["b"]} or
                        "node_modules/b" not in entries):
                    raise AssertionError(("unexpected transformed graph",i,lock))
            if i in [13,14,18,19] and ("node_modules/b" in entries or
                                        "npmExtensionApplied" in entries["node_modules/a"]):
                raise AssertionError(("stale transformed graph",i,lock))
        return len(ref)
    configs = list(product(["cjs","mjs"],["hoisted","linked"]))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        total = sum(pool.map(compare,configs))
    print(f"Module lifecycle: {total} consecutive commands match, including ci before and after removal.")
