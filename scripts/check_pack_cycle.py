"""Install/copy archives produced by either command, using the same offline cache."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_fetch import normalize_cache
from check_ls import files
from mock_registry import compare_results
from reference import BIN, reference_command
from test_ports import guard


def project(index):
    pkg = {"name":"p", "version":"1.0.0"}
    extra = {}
    if index == 1:
        pkg |= {"name":"@s/p", "bin":"bin.js"}
        extra["project/source/bin.js"] = "#!/usr/bin/env node\n"
    elif index == 2:
        pkg |= {"dependencies":{"child":"1.0.0"}, "bundleDependencies":["child"]}
        extra |= files({"source/node_modules/child": {"name":"child","version":"1.0.0"}})
    elif index == 3:
        pkg |= {"files":["data","fix.patch"], "patchedDependencies":{"missing@1":"fix.patch"}}
        extra["project/source/fix.patch"] = "private"
    app = {"name":"app", "version":"1.0.0"}
    data = files({"":app, "source":pkg}) | extra | {
        "project/source/data": bytes(range(256)), "project/source/.gitignore":"secret\n",
        "project/source/secret":"unpacked only", "project/source/README.md":"test"}
    return Case("", files=data, dirs=("build","stage")), pkg["name"]


def cycle(npm, binary, isolated_env, index):
    case, name = project(index)
    filename = name.removeprefix("@").replace("/", "-") + "-1.0.0.tgz"
    steps = ["pack ./source --pack-destination=../build", f"pack ../build/{filename} --pack-destination=../stage",
             f"install ../stage/{filename} --no-audit", "ci --no-audit",
             f"pack ./node_modules/{name} --dry-run"]
    expected = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp)/"fixture"
        for mode in range(4):
            root.mkdir()
            cwd,env = fixture(case, root, isolated_env)
            known = set()
            for i, step in enumerate(steps):
                program = mode if mode < 2 else (mode+i)%2
                flags = [*shlex.split(step), "--ignore-scripts", "--json"]
                cmd = reference_command(npm,flags) if program==0 else [binary]
                args = [*cmd,*flags]
                start = time.time_ns()//1_000_000
                result = subprocess.run(guard([], args), cwd=cwd, env=env, capture_output=True, timeout=40)
                end = time.time_ns()//1_000_000
                raw = BIN.parent / "pack-cycle-raw" / f"{index}-{mode}-{i}"
                state = normalize_cache(snapshot(root), raw, start, end, known, pacote=True)
                current = (result.returncode, result.stdout, result.stderr, state)
                if result.returncode:
                    raise AssertionError((index,mode,i,result))
                if i == 1 and state["stage/"+filename] != state["build/"+filename]:
                    raise AssertionError(("repacking changed bytes",index,mode))
                if i in (2,3):
                    installed = "project/node_modules/" + name + "/"
                    if (state[installed+"data"][2] != bytes(range(256)) or installed+"secret" in state or
                            installed+"fix.patch" in state or
                            "patchedDependencies" in json.loads(state[installed+"package.json"][2])):
                        raise AssertionError(("unexpected installed contents",index,mode,i))
                if mode == 0:
                    expected.append(current)
                else:
                    compare_results(f"pack cycle {index} mode {mode} step {i}", expected[i], current)
            shutil.rmtree(root)


def check_pack_cycle(npm, binary, isolated_env):
    with ThreadPoolExecutor(max_workers=min(4, worker_count())) as pool:
        list(pool.map(lambda i: cycle(npm, binary, isolated_env, i), range(4)))
    print("Pack cycle: 80 pack, copy, install, ci and pack steps match with mixed executables.")
