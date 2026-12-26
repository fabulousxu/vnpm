"""npm ci regressions from test/lib/commands/ci.js, numbered by TAP preorder.

The orphan and workspace fixtures originate in the same JS helpers as the
install suite. Keep install's independent assertions and also check that
ci preserves the exact lock bytes, even when interrupted by script policy.
"""
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import gzip
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_archive import package_bytes
from check_audit_bulk import BULK
from check_cli import Case, fixture, snapshot, worker_count
from check_install_cli import checked_time
from check_install_orphans import (
    ABBREV, EVENT, INDEX, PREINSTALL, TARBALL,
    check_workspace, check_workspace_requests, orphan_cases,
    validate as validate_install, workspace_case,
)
from check_ls import files
from mock_registry import Registry, Reply, compare_results
from reference import BIN, check_temp_root, reference_command
from test_ports import guard

LOCK = "project/package-lock.json"
OLD = "project/node_modules/old.txt"
WORKSPACES = {31: 61, 32: 62, 33: 64}
ORPHANS = {n: n + 31 for n in range(20, 30)}
OBSERVE = ('if test -f node_modules/abbrev/package.json; then found=yes; else found=no; fi; '
           'printf "%s %s\\n" "$npm_lifecycle_event" "$found" >> events')


def root_case(number, *, hooks=True):
    if number in (15, 16):
        return Case(["ci", "--allow-unused-patches" if number == 15 else "--ignore-patch-failures"])
    if number == 30:
        root = {"name": "project", "version": "1.0.0", "dependencies": {"dep": "1.0.0"}}
        dep = {"version": "1.0.0", "resolved": "https://registry.npmjs.org/dep/-/dep-1.0.0.tgz"}
        lock = dict(name="project", version="1.0.0", lockfileVersion=3,
                    packages={"": root, "node_modules/dep": dep})
        return Case(["ci", "--no-audit", "--strict-allow-scripts"],
                    files=files({"": root}) | {LOCK: json.dumps(lock),
                                               "project/node_modules/dep/package.json": "{",
                                               "project/node_modules/dep/binding.gyp": "{}"})
    root = {"name": "test-package", "version": "1.0.0", "dependencies": {"abbrev": "^1.0.0"}}
    dep = {"version": "1.0.0", "resolved": "https://registry.npmjs.org/" + TARBALL}
    lock = dict(name=root["name"], version=root["version"], lockfileVersion=2, requires=True,
                packages={"": root, "node_modules/abbrev": dep}, dependencies={"abbrev": dep})
    args = ["ci", "--maxsockets=1"]
    data = {LOCK: json.dumps(lock), "project/abbrev/test": "test file"}
    if number == 3:
        data["project/node_modules/test"] = "test file that will be removed"
    elif hooks:
        # Replace the mock hook dispatcher with controlled root scripts.
        pre, post = {9: (OBSERVE, OBSERVE), 11: (PREINSTALL, EVENT), 18: (EVENT, EVENT)}[number]
        root = dict(root, scripts={"preinstall": pre, "postinstall": post})
    executable = ()
    if number == 18:
        args += ["--no-audit", "--no-fund", "--strict-allow-scripts"]
        data["project/abbrev/binding.gyp"] = "{}"
        data[OLD] = "removed by ci"
        fake = "node_modules/.bin/node-gyp"
        data[fake] = '#!/bin/sh\necho unexpected >> "$INIT_CWD/events"\nexit 9\n'
        executable = (fake,)
    return Case(args, files=data | files({"": root, "abbrev": ABBREV}), executable=executable)


def dirty_workspace(number):
    case = workspace_case(WORKSPACES[number])
    data = case.files.copy()
    lock = json.loads(data[LOCK])
    for location, pkg in lock["packages"].items():
        if "node_modules/" not in location or pkg.get("link"):
            continue
        name, version = location.split("/")[-1], pkg["version"]
        data |= files({location: {"name": name, "version": version}})
        data[f"project/{location}/{name}@{version}.txt"] = "dirty file"
    return replace(case, args=["ci", *case.args[1:]], files=data)


def check_dirty(number, state):
    targets = [("node_modules/abbrev", "1.1.0"),
               ("workspace-b/node_modules/abbrev" if number == 31 else "node_modules/lodash", "1.1.1")]
    for path, version in targets:
        name = path.split("/")[-1]
        base = f"project/{path}/"
        if (state[base + name + "@" + version + ".txt"][2] != b"dirty file"
                or json.loads(state[base + "package.json"][2]) != {"name": name, "version": version}
                or base + "index.js" in state):
            raise AssertionError((number, "expected dirty dependency", path))


def cases():
    for n in (3, 9, 11, 15, 16, 18):
        yield n, root_case(n)
    # The upstream #18 observes a mocked dispatcher on a scriptless root.
    # Retain that root too, alongside the observable pre/post hook variant.
    yield 18, root_case(18, hooks=False)
    source = dict(orphan_cases())
    for n, original in ORPHANS.items():
        case = source[original]
        yield n, replace(case, args=["ci", *case.args[1:]])
    yield 30, root_case(30)
    for n in WORKSPACES:
        yield n, dirty_workspace(n)


def routes(number):
    extra = {"package/test": "test file"} if number < 20 else {"package/index.js": INDEX}
    if number == 18:
        extra["package/binding.gyp"] = "{}"
    tarballs = {"/" + TARBALL: package_bytes(ABBREV, extra=extra)}
    for name, version in (("abbrev", "1.1.0"), ("abbrev", "1.1.1"), ("lodash", "1.1.1")):
        tarballs[f"/{name}/-/{name}-{version}.tgz"] = package_bytes(
            {"name": name, "version": version}, extra={"package/index.js": INDEX})

    def route(base, method, path, headers, body):
        if method == "POST" and path == BULK:
            return Reply({})
        if method == "GET" and path in tarballs and not body:
            return Reply(tarballs[path])
        return Reply({"error": "unexpected ci request"}, 404)

    return route


def validate_root(number, result, initial):
    code, out, err, state, requests = result
    success = number in (3, 9)
    allowed = [("POST", BULK), ("GET", "/" + TARBALL)] if success else (
        [("GET", "/" + TARBALL)] if number == 18 else [])
    if code != (0 if success else 1) or [(r[0], r[1]) for r in requests] != allowed:
        raise AssertionError((number, code, err, requests))
    pkg = "project/node_modules/abbrev"
    event = state.get("project/events")
    if success:
        audit = requests[0]
        if (audit[2]["content-encoding"] != "gzip" or json.loads(gzip.decompress(audit[3])) != {"abbrev": ["1.0.0"]}
                or b"added 1 package, and audited 2 packages in " not in out
                or json.loads(state[pkg + "/package.json"][2]) != ABBREV
                or state[pkg + "/test"][2] != b"test file"):
            raise AssertionError((number, "expected an audited install", out, err))
        ok = "project/node_modules/test" not in state
        if number == 9:
            ok = ok and event[2] == b"preinstall no\npostinstall yes\n"
    elif number == 11:
        ok = (event[2] == b"preinstall\n" and b"preinstall failed" in err.splitlines() and pkg not in state)
    elif number in (15, 16):
        ok = b"npm error code ECIPATCHFLAG" in err
    elif number == 18:
        has_hooks = "scripts" in json.loads(initial["project/package.json"][2])
        expected = b"preinstall\n" if has_hooks else None
        ok = (b"ESTRICTALLOWSCRIPTS" in err and b"abbrev@1.0.0 (install: node-gyp rebuild)" in err
              and (event[2] if event else None) == expected
              and (not has_hooks or OLD not in state) and pkg not in state)
    elif number == 30:
        ok = (b"ESTRICTALLOWSCRIPTS" in err and b"dep@1.0.0 (install: node-gyp rebuild)" in err
              and b"EJSONPARSE" not in err and state["project/node_modules/dep/binding.gyp"][2] == b"{}"
              and state["project/node_modules/dep/package.json"][2] == b"{")
    else:
        raise AssertionError(number)
    if not ok:
        raise AssertionError((number, "unexpected ci result", out, err, event))


def validate_ci(number, project, initial, results):
    for result in results:
        if result[3].get(LOCK) != initial.get(LOCK):
            raise AssertionError((number, "ci modified the input lock"))
    if number in ORPHANS:
        validate_install(ORPHANS[number], project, results)
    elif number in WORKSPACES:
        code, out, err, state, requests = results[0]
        if code:
            raise AssertionError((number, code, out, err))
        check_workspace(WORKSPACES[number], state, after=True)
        check_workspace_requests(WORKSPACES[number], requests)
    else:
        for result in results:
            validate_root(number, result, initial)


def check_ci_retention(initial, npm_result, vnpm_result):
    # ci.js #18, original scriptless root. As in check_extract, the npm
    # cleanup is already committed. Without a preinstall script vnpm's
    # cleanup and build remain one transaction, which is rolled back.
    old = initial[OLD]
    if (old[0] != "file" or old[2] != b"removed by ci" or OLD in npm_result[3]
            or vnpm_result[3] != {**npm_result[3], OLD: old}
            or npm_result[:3] != vnpm_result[:3] or npm_result[4] != vnpm_result[4]):
        raise AssertionError(("ci.js #18 must retain exactly the original file in vnpm",
                              npm_result, vnpm_result))


def check_ci_orphans(npm, binary, isolated_env):
    scenarios = list(cases())
    if [n for n, _ in scenarios] != [3, 9, 11, 15, 16, 18, 18, *range(20, 34)]:
        raise AssertionError("incomplete ci case list")
    if ["scripts" in json.loads(c.files["project/package.json"]) for n, c in scenarios if n == 18] != [True, False]:
        raise AssertionError("expected both controlled hooks and an unmodified root for ci.js #18")
    raw = BIN.parent / "ci-orphans-raw"
    raw.mkdir(exist_ok=True)
    run = Path(tempfile.mkdtemp(dir=raw))
    parent = check_temp_root(npm.parent)

    def compare(item):
        number, case = item
        retention = number == 18 and "scripts" not in json.loads(case.files["project/package.json"])
        commands = [case.args]
        if number == 3:
            commands.append(case.args)
        elif 20 <= number <= 27:
            commands.append(["install-scripts", "ls"])
        sides = []
        baseline = None
        with Registry(routes(number), accept_order=True) as server, tempfile.TemporaryDirectory(dir=parent) as tmp:
            root = Path(tmp) / "fixture"
            data = {k: v.replace("{URL}", server.url) for k, v in case.files.items()}
            for label in ("npm", "vnpm"):
                root.mkdir()
                cwd, env = fixture(replace(case, files=data), root, isolated_env)
                env.update(server.env(), UV_THREADPOOL_SIZE="1")
                initial = snapshot(root)
                if baseline is None:
                    baseline = initial
                elif initial != baseline:
                    raise AssertionError(("ci initial files differ", number, baseline, initial))
                if number in WORKSPACES:
                    check_dirty(number, initial)
                results = []
                for step, args in enumerate(commands):
                    server.requests.clear()
                    cmd = reference_command(npm, args) if label == "npm" else [binary]
                    start = time.monotonic_ns()
                    proc = subprocess.run(guard([server.server.server_port], [*cmd, *args]),
                                          cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                          capture_output=True, timeout=40)
                    elapsed = (time.monotonic_ns() - start) // 1_000_000
                    out = proc.stdout
                    if args[0] == "ci" and not proc.returncode and "--json" not in args:
                        out = checked_time(out, elapsed, run / f"{number}-{step}-{label}.stdout")
                    results.append((proc.returncode, out, proc.stderr, snapshot(root), list(server.requests)))
                validate_ci(number, cwd, initial, results)
                sides.append(results)
                shutil.rmtree(root)
        for step, (a, b) in enumerate(zip(*sides, strict=True)):
            if retention:
                check_ci_retention(baseline, a, b)
            else:
                compare_results(f"ci.js #{number} step {step + 1}", a, b)
        return (0, len(sides[0])) if retention else (len(sides[0]), 0)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        totals = list(pool.map(compare, scenarios))
    matches, retained = map(sum, zip(*totals, strict=True))
    if (matches, retained) != (29, 1):
        raise AssertionError(("unexpected ci command counts", matches, retained))
    print(f"CI lifecycle, orphans and workspaces: {matches} CLI pairs match, one rollback difference verified (raw in {run}).")
