"""npm install/ci/update/rm/prune/dedupe dry runs, guarded by a network-denying launcher."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_ls import files
from reference import BIN
from test_ports import guard


def sample():
    app = {"name": "app", "version": "1.0.0"}
    local = {"name": "x", "version": "1.2.0", "funding": "https://example.invalid"}
    linked = {**app, "dependencies": {"x": "file:x"}}
    lock = {**app, "lockfileVersion": 3, "requires": True,
            "packages": {"": linked, "node_modules/x": {"resolved": "x", "link": True}, "x": local}}
    return app, local, linked, lock


def with_lock(data, lock):
    return {**data, "project/package-lock.json": json.dumps(lock, indent=2)+"\n"}


def dry(cmd, data=None, *, text=False, **kw):
    extra = " --dry-run --ignore-scripts --no-audit" + ("" if text else " --json")
    return Case(cmd + extra, files=data or {}, env={"UV_THREADPOOL_SIZE": "1"}, **kw)


def previews():
    app, local, linked, lock = sample()
    old = {"name": "unused", "version": "0.0.1"}
    basic = files({"": app, "x": local})
    use = files({"": linked, "x": local})
    locked = with_lock(use, lock)
    dirty = {**locked, **files({"node_modules/unused": old})}
    for cmd, data in product(["install", "ci", "up", "rm x", "prune", "dedupe", "find-dupes"],
                             [{}, basic, use, locked, dirty]):
        yield dry(cmd, data)
    for flags in ["", "--no-fund", "--long", "--silent", "--package-lock-only", "--no-package-lock",
                  "--no-bin-links", "--no-save", "--install-links", "--install-strategy=nested"]:
        for cmd, data in [("install ./x", basic), ("i", use), ("ci", dirty)]:
            yield dry(cmd+" "+flags, data)
    for cmd in ["i", "ci", "prune", "dedupe", "uninstall x"]:
        yield dry(cmd, dirty, links={"project/node_modules/x": "../x"})
    for cmd in ["i ./missing", "i ./x", "i foo", "update foo@1", "remove x@1", "rm", "i --allow-scripts=a",
                "i --allow-directory=none ./x", "i --allow-directory=root ./x", "up --depth=1",
                "i --no-save ./x", "i --save-exact ./x", "i -D ./x", "i -O ./x", "i --save-peer ./x"]:
        yield dry(cmd, basic)
    for cmd in ["ci --allow-unused-patches", "ci --no-ignore-patch-failures", "ci -g", "i -g --package-lock-only",
                "dedupe -g", "i -g", "i -g x", "rm -g", "update -g", "uninstall -g x", "find-dupes -g"]:
        yield dry(cmd, basic)
    for cmd in ["ci", "i", "rm x"]:
        yield dry(cmd, {**locked, "project/package.json": "bad"})
        yield dry(cmd, {**locked, "project/package-lock.json": "{bad"})
        yield dry(cmd, with_lock(use, {**lock, "lockfileVersion": 50}))
    for cmd in ["ci", "ci --package-lock-only", "i"]:
        yield dry(cmd, {**locked, "project/.npm-extension.cjs": "throw new Error('must not execute')"})
        yield dry(cmd, {**locked, "project/.npm-extension.cjs": "", "project/.npm-extension.mjs": ""})
        yield dry(cmd, with_lock(use, {**lock, "packages": {"": linked}}))
        yield dry(cmd, with_lock(use, {**lock, "packages": {**lock["packages"], "x": {**local,"version": "2.0.0"}}}))
    for section in ["dependencies","optionalDependencies","devDependencies"]:
        data = files({"":{**app,section:{"x":"file:x"}}, "x":local})
        for flag in ["--omit=dev", "--omit=optional", "--include=dev --omit=dev"]:
            yield dry("i "+flag, data)
    for cmd in ["i", "i --color=always", "ci", "rm x", "find-dupes", "dedupe", "i --no-fund", "prune"]:
        yield dry(cmd, dirty, text=True)
    yield Case("find-dupes --json", files=dirty)
    for cmd in ["install", "i -w x", "i -w missing", "i --workspaces", "i --no-workspaces", "i ./dep -w x",
                "i ./dep -w x --include-workspace-root", "rm dep -w x", "prune -w x", "ci -w x"]:
        data = files({"": {**app, "workspaces":["packages/*"]}, "packages/x": local,
                      "packages/y":{"name":"y","version":"2.3.4"}, "dep":{"name":"dep","version":"1.0.0"}})
        yield dry(cmd, data)


def boundaries():
    app, loc, linked, lock = sample()
    commands = ["i", "ci", "dedupe", "prune", "find-dupes"]
    for cmd in commands:
        for fields in [{"engines": {"node": "<6"}}, {"os": ["!linux"]}, {"cpu": ["nonsense"]},
                       {"libc": ["!glibc"]}, {"engines": {"npm": "<9"}},
                       {"dependencies": {"x": "file:x"}, "overrides": {"x": "^2"}},
                       {"patchedDependencies": {"foo": "a.patch"}},
                       {"packageExtensions": {"foo": {"os": ["a"]}}}, {"scripts": {"install": "true"}}]:
            yield dry(cmd, with_lock(files({"": {**linked, **fields}, "x": loc}), lock))
    for args in ["i --engine-strict", "i --force", "i --ignore-scripts=false --engine-strict",
                 "i --engine-strict --force"]:
        yield dry(args, files({"": {**app, "engines": {"npm": "^6", "node": "<14"}}}))
    for cmd in ["i --silent", "install", "ci", "update", "dedupe"]:
        for spec in [{"x": "file:missing"}, {"x": "file:missing.tgz"}, {"x": "file:x"}]:
            yield dry(cmd, files({"": {**app, "dependencies": spec}, "x": loc}))
    for cmd in ["i", "ci", "prune", "update", "rm x", "dedupe"]:
        for level in ["--no-workspaces", "--workspaces", "-w y", "-w x", "-w x --include-workspace-root"]:
            yield dry(cmd+" "+level, files({"": {**app, "workspaces": ["packages/*"]}, "packages/x": loc,
                                           "packages/y": {"name": "y", "version": "2.3.4"}}))
    for cmd in ["i -g", "i -g ./x", "rm -g", "rm -g x", "up -g", "up -g x", "i -g x"]:
        for exist in [False, True]:
            installed = {"prefix/lib/node_modules/x/package.json": json.dumps(loc)} if exist else {}
            yield dry(cmd, {**files({"": app, "x": loc}), **installed}, dirs=("prefix/lib",))


TIME = re.compile(rb"(?m)^((?:up to date|(?:added|removed|changed) [0-9]+ packages?).* in )([0-9]+)(ms|s|m|h|d)$")


def checked_time(raw, elapsed, dest):
    matches = list(TIME.finditer(raw))
    if len(matches) != 1:
        raise AssertionError(("expected one elapsed-time summary", raw))
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(raw)
    m, = matches
    amount, unit = int(m[2]), m[3]
    scale = {b"ms": 1, b"s": 1000, b"m": 60000, b"h": 3600000, b"d": 86400000}[unit]
    if (unit == b"ms" and amount >= 1000) or (scale > 1 and amount == 0) or amount * scale > elapsed + scale//2 + 3:
        raise AssertionError((raw, elapsed))
    return raw[:m.start(2)] + b"<elapsed>" + raw[m.end(3):]


def pair(npm, binary, isolated_env, case, i):
    args = shlex.split(case.args) if isinstance(case.args,str) else case.args
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        for label, cmd in [("npm", ["node", "--no-global-search-paths", npm/"bin/npm-cli.js"]), ("vnpm", [binary])]:
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            before = snapshot(root)
            start = time.monotonic_ns()
            proc = subprocess.run(guard([], [*cmd, *args]), cwd=cwd, env=env, capture_output=True, timeout=40)
            elapsed = (time.monotonic_ns()-start)//1_000_000
            out = proc.stdout
            if not proc.returncode and "--json" not in args and "--silent" not in args:
                out = checked_time(out, elapsed, BIN.parent/"install-raw"/f"{i}-{label}.txt")
            after = snapshot(root)
            results.append((proc.returncode, out, proc.stderr, after))
            shutil.rmtree(root)
            if {k:v for k,v in before.items() if k.startswith("project/")} != {
                    k:v for k,v in after.items() if k.startswith("project/")}:
                raise AssertionError(("preview changed project", label, case))
    return results


def check_install_cli(npm, binary, isolated_env):
    cases = [*previews(), *boundaries()]

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, i)
        if a != b:
            raise AssertionError((i, case, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(cases)))
    print(f"Installation previews: {len(cases)} CLI cases match (exit, streams and files, elapsed time validated).")
