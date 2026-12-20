"""Compare writable installs with npm CLI. Mirrors test/lib/commands/ci.js,
install.js, uninstall.js and Arborist test/arborist/reify.js save cases."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_fetch import normalize_cache
from check_install_cli import checked_time, sample, with_lock
from check_ls import files
from reference import BIN
from test_ports import guard


def install(cmd, data=None, *, text=False, **kw):
    flags = " --ignore-scripts --no-audit" + ("" if text else " --json")
    return Case(cmd + flags, files=data or {}, env={"UV_THREADPOOL_SIZE": "1"}, **kw)


def only(cmd, data=None, **kw):
    return install(cmd + " --package-lock-only", data, **kw)


def lock_cases():
    app, loc, linked, lock = sample()
    basic = files({"": app, "x": loc})
    use = files({"": linked, "x": loc})
    locked = with_lock(use, lock)
    dirty = {**locked, "project/node_modules/old/temp": "old",
             "project/node_modules/.cache/keep": "data", "project/node_modules/.package-lock.json": "{}"}
    for cmd, data in product(["i", "ci", "up", "rm x", "prune", "dedupe"],
                             [{}, basic, use, locked, dirty]):
        yield only(cmd, data)
    for cmd, flag in product(["i", "ci", "up", "up x", "rm x", "prune", "dedupe"],
                             ["--no-save", "--save", "--no-package-lock", "--lockfile-version=1",
                              "--lockfile-version=2", "--lockfile-version=3", "--no-format-package-lock"]):
        yield only(cmd+" "+flag, dirty)
    for flag in ["", "-D", "-O", "-P", "--save-peer", "-D -B", "--no-save", "--install-links",
                 "--no-package-lock", "--omit=dev -D", "--omit=optional -O", "--save-exact", "--save-prefix=~",
                 "--package-lock-only --no-package-lock", "--no-format-package-lock", "--no-fund"]:
        yield only("i ./x "+flag, basic)
        yield only("i ./x "+flag, dirty, links={"project/node_modules/x": "../x"})
    for cmd in ["i ./x", "i ./missing", "i foo", "i --allow-directory=none ./x", "rm x", "prune"]:
        yield only(cmd, files({"x": loc}))
    for cmd in ["i", "ci", "up", "rm x"]:
        yield only(cmd, {**dirty, "project/package.json": "bad"})
        yield only(cmd, {**dirty, "project/package-lock.json": "{bad"})
        yield only(cmd, with_lock(dirty, {**lock, "lockfileVersion": 20}))
        yield only(cmd, with_lock(dirty, {**lock, "packages": {"": linked}}))
        yield only(cmd, {**dirty, "project/.npm-extension.cjs": "throw Error('never run')"})
        yield only(cmd, {**dirty, "project/yarn.lock": "# yarn lockfile v1\n"})
        yield only(cmd, {**dirty, "project/npm-shrinkwrap.json": "not a lock"})
    for indent, newline, cmd in product(["\t", 2, 4, None], ["\n","\r\n"], ["i ./x", "rm x"]):
        raw = json.dumps({**linked,"private": True, "abc": [1,2]}, indent=indent)
        raw = raw.replace("\n", newline) + newline
        yield only(cmd, {**dirty, "project/package.json": raw}, executable=("project/package.json",))
    for cmd, deps in product(["i -D ./x","i -O ./x","i -P ./x","i --save-peer ./x","i ./x","rm x"],
                             ["dependencies","devDependencies","optionalDependencies","peerDependencies"]):
        yield only(cmd, files({"": {**app, deps: {"x":"file:x"}}, "x": loc}))
    work = {**app, "workspaces": ["members/*"]}
    member = {"name": "a", "version": "1.2.3"}
    for cmd in ["i", "i ./x", "i -w a ./x", "i -w b ./x -D", "i --workspaces ./x",
                "i --workspaces --include-workspace-root ./x", "i ./members/a",
                "i -w b ./members/a", "i --no-workspaces", "i -w missing",
                "rm x -w a", "rm x --workspaces", "prune --workspaces", "up -w a"]:
        yield only(cmd, files({"": work, "members/a": member, "members/b": {**loc, "name": "b"}, "x": loc}))
    for cmd in ["i", "up", "ci", "prune", "dedupe", "rm x"]:
        yield only(cmd, dirty, text=True)


def pair(npm, binary, isolated_env, case, i):
    args = shlex.split(case.args) if isinstance(case.args, str) else case.args
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        for label, cmd in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]), ("vnpm", [binary])]:
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            before = snapshot(root)
            first = time.time_ns() // 1_000_000
            start = time.monotonic_ns()
            proc = subprocess.run(guard([], [*cmd, *args]), cwd=cwd, env=env, capture_output=True, timeout=40)
            elapsed = (time.monotonic_ns()-start)//1_000_000
            last = time.time_ns() // 1_000_000
            out = proc.stdout
            if not proc.returncode and "--json" not in args and "--silent" not in args:
                out = checked_time(out, elapsed, BIN.parent/"reify-raw"/f"{i}-{label}.txt")
            after = snapshot(root)
            if any("/_cacache/index-v5/" in k for k in after):
                after = normalize_cache(after, BIN.parent / "reify-raw" / f"{i}-{label}", first, last, pacote=True)
            if args[0] == "ci":
                for name in ["project/package.json", "project/package-lock.json"]:
                    if before.get(name) != after.get(name):
                        raise AssertionError(("ci wrote project metadata", label, name, case))
                if b"EUSAGE" in proc.stderr and before != after:
                    raise AssertionError(("ci cleaned before validation", label, case))
            results.append((proc.returncode, out, proc.stderr, after))
            shutil.rmtree(root)
    return results


def check_reify(npm, binary, isolated_env):
    cases = [*lock_cases(), *sources()]

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, i)
        if a != b:
            raise AssertionError((i, case, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(cases)))
    print(f"Writable installs: {len(cases)} CLI cases match (exit, streams and files, elapsed time validated).")


def sources():
    from check_archive import package_bytes
    app, loc, linked, lock = sample()
    project = files({"": linked, "x": loc})
    for cmd in ["i", "ci", "dedupe", "i --no-save", "rm x --no-save", "up", "up x", "up x --save"]:
        for raw in ["# hello\n", "x@1:\n  version \"1.0.0\"\n", "invalid yarn data\n"]:
            yield only(cmd, {**with_lock(project, lock), "project/yarn.lock": raw})
    for name in ["p", "@scope/p", "alias"]:
        pkg = {"name": name, "version": "1.0.0", "license": "MIT", "bin": "run.js",
               "funding": "https://example.invalid", "scripts": {"install": "exit 1"}}
        blob = package_bytes(pkg, extra={"package/run.js": "#!/usr/bin/env node\n"})
        base = {**files({"": app}), "project/p.tgz": blob}
        for cmd in ["i ./p.tgz", "i ./p.tgz -D", "i ./p.tgz --lockfile-version=1",
                    "i ./p.tgz --lockfile-version=2", "i ./p.tgz --no-save", "i newname@file:p.tgz",
                    "i ./p.tgz --save-exact", "i ./p.tgz --save-optional", "i ./p.tgz --save-peer"]:
            yield only(cmd, base)
        deps = {**app, "dependencies": {name:"file:p.tgz"}}
        for field in [{}, {"packageExtensions": {name+"@*": {"peerDependenciesMeta": {"x": {"optional": True}}}}},
                      {"patchedDependencies": {name+"@1.0.0": "pkg.patch"}}]:
            data = {**base, **files({"": {**deps, **field}}), "project/pkg.patch": "test\n"}
            for cmd in ["i", "rm "+name]:
                yield only(cmd, data, dirs=("project/node_modules",))
    for cmd in ["i", "i ./p.tgz", "i -O ./p.tgz"]:
        for body in [b"", b"tar error", package_bytes({"name":"p"}), package_bytes({})]:
            yield only(cmd, {"project/p.tgz": body, **files({"": {**app, "dependencies": {"p":"file:p.tgz"}}})})
