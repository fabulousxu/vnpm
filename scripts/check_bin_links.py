"""Compare bin-links POSIX behavior inside Arborist reify and rebuild."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
from pathlib import Path
import shlex
import subprocess
import tempfile

from check_archive import package_bytes
from check_cli import fixture, snapshot, worker_count
from check_extract import locked
from check_install_cli import sample
from check_install_links import run_series
from check_ls import files
from check_reify import install, pair
from test_ports import guard


DOS = "#!/bin/sh\r\necho example\r\n"
SCRIPT = "#!/bin/sh\necho abc\n"


def executable(name="p", target="bin/run.js"):
    return {"name":name, "version":"1.0.0", "bin":target}


def series():
    app, *_ = sample()
    for name in ["p", "@scope/p"]:
        data = {**files({"":app,"p":executable(name)}), "project/p/bin/run.js":DOS}
        yield data, ["i ./p", "i", "ci", "up", "rm "+name]
        yield data, ["i ./p --no-bin-links", "i", "ci --no-bin-links", "i", "prune", "rm "+name]
    data = {**files({"": {**app,"workspaces":["pkgs/*"]}, "pkgs/p":executable()}),
            "project/pkgs/p/bin/run.js": DOS}
    yield data, ["i", "i -w p", "ci", "prune", "rm p"]


def cases():
    app, *_ = sample()
    for name, script in product(["p", "@scope/p"], [DOS, SCRIPT, b"\xff\x00\n", "", None]):
        pkg = executable(name)
        extra = {"package/bin/run.js":script} if script is not None else {}
        body = package_bytes(pkg, extra=extra)
        local = files({"":app, "p":pkg})
        if script is not None:
            local["project/p/bin/run.js"] = script
        for cmd in ["i ./p", "i ./p --install-links", "i ./p --no-save", "i ./p --no-bin-links"]:
            yield install(cmd, local)
        for cmd in ["i ./p.tgz", "i ./p.tgz --umask=077", "i ./p.tgz --no-save", "i ./p.tgz -D"]:
            yield install(cmd, {**files({"":app}), "project/p.tgz":body})
        yield install("i", locked(pkg, body))
        yield install("ci", locked(pkg, body))
    for bins in [["bin/x", "bin/y"], {"x":"bin/x", "nested/y":"bin/y"},
                 {"x":"./bin/x","y":"bin/x"}, {"x":"../bin/x"}, {"x":"a/../bin/x"}]:
        pkg = executable(target=bins)
        body = package_bytes(pkg, extra={"package/bin/x":DOS,"package/bin/y":SCRIPT})
        yield install("i ./p.tgz", {**files({"":app}),"project/p.tgz":body})
        yield install("i ./p", {**files({"":app,"p":pkg}),"project/p/bin/x":DOS,"project/p/bin/y":SCRIPT})
    for first, second in [("z","a"), ("a","z"), ("@b/p","a"), ("p","@b/z")]:
        for missing in [None, "x", "y"]:
            data = files({"":{**app,"dependencies":{first:"file:x", second:"file:y"}},
                          "x":executable(first, {"cli":"run"}), "y":executable(second, {"cli":"run"})})
            for name in ["x", "y"]:
                if name != missing:
                    data["project/"+name+"/run"] = DOS + name
            yield install("i", data)
    dest = "project/node_modules/.bin/p"
    for existing in [None,"../p/bin/run.js","../old/bin","../../elsewhere"]:
        local = {**files({"":app,"p":executable()}),"project/p/bin/run.js":DOS}
        if existing is None:
            local[dest] = "old"
        yield install("i ./p", local, links={dest:existing} if existing else {})
    for cmd in ["i","i --no-bin-links","prune", "rm p","rm p --no-bin-links"]:
        for stale in [False,True]:
            local = files({"":app, "node_modules/p":executable()})
            local["project/node_modules/p/bin/run.js"] = SCRIPT
            if stale:
                local[dest] = "old"
            yield install(cmd, local, links={} if stale else {dest:"../p/bin/run.js"})


def guards(npm, binary, isolated_env):
    app, *_ = sample()
    data = {**files({"":app,"p":executable()}),"outside/run.js":DOS}
    protected = [
        install("i ./p", data, links={"project/p/bin/run.js":"../../../outside/run.js"}),
        install("i ./p", data, links={"project/p/bin":"../../outside"}),
        install("i ./p", {**data, "project/p/bin/run.js":DOS}, links={"project/node_modules/.bin":"../../outside"}),
        install("i ./p", {**data, "project/p/bin/run.js":DOS,"project/node_modules/.bin/p/file":"old"}),
        install("rm p", {**files({"": app, "node_modules/p": executable()}),
                         "project/node_modules/.bin/p/file":"keep"}),
        install("i ../outside", {**data, "outside/package.json":'{"name":"ext","bin":"run.js"}'}),
    ]
    for c in protected:
        with tempfile.TemporaryDirectory(dir=npm.parent) as name:
            root = Path(name)
            cwd, env = fixture(c, root, isolated_env)
            before = snapshot(root)
            r = subprocess.run(guard([], [binary,*shlex.split(c.args)]), cwd=cwd, env=env,
                               timeout=40, capture_output=True)
            if r.returncode != 1 or b"EINSTALL" not in r.stderr or before != snapshot(root):
                raise AssertionError(("unsafe executable target", c, r, before, snapshot(root)))
    print(f"Bin path guards: {len(protected)} vnpm-only unsafe targets rejected without changes.")


def check_bin_links(npm, binary, isolated_env):
    items = list(cases())
    repeated = list(series())

    def compare(item):
        i, case = item
        a,b = pair(npm,binary,isolated_env,case,"bin-"+str(i))
        if a != b:
            raise AssertionError((i, case, a, b))

    def sequence(item):
        a,b = run_series(npm,binary,isolated_env,*item)
        if a != b:
            raise AssertionError((item,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(items)))
        list(pool.map(sequence, repeated))
    print(f"Executable links: {len(items)} cases and {sum(len(x[1]) for x in repeated)} repeated steps match.")
    guards(npm, binary, isolated_env)
