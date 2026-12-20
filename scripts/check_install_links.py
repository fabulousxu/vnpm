"""Actual local reification. See test/lib/commands/{ci,install,prune}.js
and workspaces/arborist/test/arborist/reify.js (links, workspaces, omit, rollback)."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from check_ls import files
from check_install_cli import sample, with_lock
from check_reify import install, pair
from test_ports import guard


def cases():
    app, loc, linked, lock = sample()
    basic = files({"": app, "x": loc})
    use = files({"": linked, "x": loc})
    locked = with_lock(use, lock)
    prior = {"name": "old", "version": "3.0.0", "dependencies": {"extra": "*"}}
    dirty = {**locked, **files({"node_modules/old": prior, "node_modules/@scope/old": {**prior,"name":"@scope/old"},
                               "node_modules/old/node_modules/extra": {**prior, "name": "extra"}}),
             "project/node_modules/.cache/value": "keep", "project/node_modules/.store/p/a": "stale"}
    commands = ["install", "ci", "up", "rm x", "prune", "dedupe"]
    for cmd, data in product(commands, [{}, basic, use, locked, dirty]):
        yield install(cmd, data)
    for cmd, target in product(commands, ["../x", "../old", "../missing"]):
        data = {**dirty, **files({"old": {**loc, "name":"old","version":"2.1.0"}})}
        yield install(cmd, data, links={"project/node_modules/x": target})
    for cmd, name in product(commands, ["missing", "old", "installed"]):
        data = {**locked, "project/node_modules/.note": "text"}
        if name == "old":
            data.update(files({"node_modules/x": {**loc, "version": "0.4.0"}}))
        if name == "installed":
            data.update(files({"node_modules/x": loc}))
        yield install(cmd, data, text=True)
    for flag in ["", "-D", "-O", "-P", "--save-peer", "-D -B", "--no-save", "--no-bin-links",
                 "--no-package-lock", "--omit=dev -D", "--omit=optional -O", "--save-exact", "--save-prefix=~",
                 "--no-format-package-lock", "--no-fund", "--lockfile-version=1", "--lockfile-version=2"]:
        yield install("i ./x "+flag, basic)
        yield install("i ./x "+flag, dirty, links={"project/node_modules/x": "../x"})
        yield install("i ./x "+flag, files({"": app, "x": {**loc,"name":"@scope/x"}}))
    for section in ["dependencies", "devDependencies", "optionalDependencies","peerDependencies"]:
        data = files({"": {**app, section: {"x": "file:x"}}, "x": loc})
        for flag in ["--omit=dev","--omit=optional","--omit=peer", "--include=dev"]:
            yield install("i "+flag, data, dirs=("project/node_modules",))
    for cmd in ["i", "ci", "prune", "update", "rm x", "dedupe", "i ./missing", "i -w missing"]:
        yield install(cmd, {**dirty, "project/package.json": "{"})
        yield install(cmd, with_lock(dirty, {**lock,"lockfileVersion":21}))
        yield install(cmd, with_lock(dirty, {**lock,"packages":{"":linked}}))
        yield install(cmd, {**dirty, "project/yarn.lock": "# hello\n"})
    for cmd in ["i", "ci", "prune", "dedupe", "up", "rm x", "i ./x"]:
        yield Case(cmd+" --no-audit --json", files=use)
    for cmd in ["i", "i ./x", "i -w a ./x", "i -w @scope/b ./x -D", "i --workspaces ./x",
                "i --workspaces --include-workspace-root ./x", "i ./packages/a", "i -w a ./packages/b",
                "i --no-workspaces", "i -w b", "i -w missing", "rm x -w a", "rm x --workspaces",
                "prune --workspaces", "up -w a", "i -w @scope/b", "prune --no-workspaces", "dedupe -w a"]:
        ws = {**app, "workspaces":["packages/*"]}
        member = {"name":"a","version":"1.2.3"}
        data = files({"":ws, "packages/a":member, "packages/b":{**loc,"name":"@scope/b"},"x":loc})
        yield install(cmd, data)
        yield install(cmd, {**data, "project/node_modules/.store/old/a": "old", **files({
            "node_modules/old":prior, "packages/b/node_modules/not-selected":prior})},
            links={"project/node_modules/@scope/b":"../../packages/b"})
    for cmd in ["i", "i ./x", "i -D ./x", "up", "rm x"]:
        yield install(cmd, {**use, "project/x/file.txt": "precious",
                            "project/node_modules/x/extra": "old",
                            "project/node_modules/x/node_modules/foo/package.json": json.dumps(prior)})
        yield install(cmd, files({"":linked, "x":{**loc,"dependencies":{"y":"file:../y"}},
                                  "y":{"name":"y", "version":"1.5.0"}}))


def repeat_cases():
    app, loc, linked, lock = sample()
    projects = [files({"":app,"x":loc}), files({"":linked,"x":loc}),
                files({"": {**app,"workspaces":["x"]},"x":loc})]
    for data in projects:
        for cmds in [["i ./x", "i", "i", "ci", "ci"], ["i ./x", "rm x", "i ./x", "dedupe", "prune"],
                     ["i -D ./x", "i --omit=dev", "i --include=dev", "rm x"]]:
            yield data, cmds


def run_series(npm, binary, isolated_env, data, cmds):
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        for executable in [["node", "--no-global-search-paths", npm/"bin/npm-cli.js"], [binary]]:
            root.mkdir()
            cwd, env = fixture(install("i", data), root, isolated_env)
            series = []
            for cmd in cmds:
                args = shlex.split(install(cmd).args)
                proc = subprocess.run(guard([], [*executable,*args]), cwd=cwd, env=env, capture_output=True, timeout=40)
                series.append((proc.returncode,proc.stdout,proc.stderr,snapshot(root)))
            results.append(series)
            shutil.rmtree(root)
    return results


def check_links(npm, binary, isolated_env):
    group = list(cases())
    repeated = list(repeat_cases())

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, "links-"+str(i))
        if a != b:
            raise AssertionError((i, case, a, b))

    def series(item):
        a, b = run_series(npm, binary, isolated_env, *item)
        if a != b:
            raise AssertionError((item, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(group)))
        list(pool.map(series, repeated))
    print(f"Local install: {len(group)} cases and {sum(len(x[1]) for x in repeated)} repeated steps match.")
    check_guards(npm, binary, isolated_env)


def check_guards(npm, binary, isolated_env):
    app, loc, linked, lock = sample()
    scoped = {"name":"@scope/p","version":"1.0.0"}
    data = files({"": {**app,"dependencies":{"x":"file:x","@scope/p":"file:p"}},
                  "x":loc,"p":scoped})
    target = {"outside/file":"sentinel", "outside/p/data":"unchanged",
              "outside/package.json":json.dumps(app)}
    # Entry guards are stricter than npm. Never let a CLI follow these
    # links for a write. All targets are still inside the disposable fixture.
    cases = [
        install("i", {**data, **target}, links={"project/node_modules":"../outside"}),
        install("i", {**data, **target}, links={"project/node_modules/@scope":"../../outside"}),
        install("i", {**data, **target}, links={"project/package-lock.json":"../outside/file"}),
        install("i ./x", {**files({"x":loc}), **target}, links={"project/package.json":"../outside/package.json"}),
        install("ci", {**with_lock(files({"":linked, "x":loc}), lock), **target},
                links={"project/node_modules":"../outside"}),
    ]
    for c in cases:
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td)
            cwd, env = fixture(c, root, isolated_env)
            old = snapshot(root)
            result = subprocess.run(guard([], [binary,*shlex.split(c.args)]), cwd=cwd, env=env,
                                    capture_output=True, timeout=40)
            if result.returncode != 1 or b"EINSTALL" not in result.stderr or old != snapshot(root):
                raise AssertionError(("unsafe install", c, result, old, snapshot(root)))
    print(f"Install guards: {len(cases)} vnpm-only unsafe targets rejected without tree changes.")
