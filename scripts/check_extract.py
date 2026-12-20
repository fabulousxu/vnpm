"""Local package placement against the CLI and pacote file and directory fetchers."""

import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json

from check_archive import package_bytes, tar_bytes
from check_cli import worker_count
from check_install_cli import sample, with_lock
from check_ls import files
from check_reify import install, pair


def fixture(name="p"):
    pkg = {"name": name, "version": "2.1.0", "license": "MIT", "funding":"https://example.invalid"}
    extra = {"package/file.txt":"hello", "package/start.sh":"echo hi", "package/empty/":None,
             "package/.gitignore":"git", "package/lib/.gitignore":"file", "package/lib/.npmignore":"both",
             "package/.npmrc":"abc=example", "package/lib/世界":bytes(range(256))}
    return pkg, extra


def locked(pkg, body, alg="sha512"):
    app, *_ = sample()
    sig = alg+"-"+base64.b64encode(hashlib.new(alg, body).digest()).decode()
    name = pkg["name"]
    root = {**app,"dependencies":{name:"file:p.tgz"}}
    lock = {**app, "lockfileVersion":3,"requires":True,
            "packages":{"":root, "node_modules/"+name: {**pkg, "resolved":"file:p.tgz", "integrity":sig}}}
    return with_lock({**files({"":root}), "project/p.tgz":body},lock)


def cases():
    app, *_ = sample()
    for name, zipped in product(["p","@scope/p"], [True, False]):
        pkg, extra = fixture(name)
        body = package_bytes(pkg, zipped, extra)
        basic = {**files({"":app}),"project/p.tgz":body}
        use = {**files({"": {**app, "dependencies":{name:"file:p.tgz"}}}), "project/p.tgz":body}
        for flag in ["", "-D", "-O", "-D --omit=dev", "-O --omit=optional", "--save-peer",
                     "--lockfile-version=1", "--lockfile-version=2", "--umask=077", "--umask=027",
                     "--no-save", "--prefer-online", "--ignore-extension"]:
            yield install("i ./p.tgz "+flag, basic)
        for cmd in ["i", "prune", "up", "up "+name, "i --prefer-online", "i --no-package-lock"]:
            yield install(cmd, use)
        for cmd, alg in product(["i","ci","up","rm "+name], ["sha512","sha1"]):
            yield install(cmd, locked(pkg, body, alg))
        for cmd in ["i", "i --no-save", "ci", "prune"]:
            yield install(cmd, {**locked(pkg,body), **files({"node_modules/"+name: {**pkg,"version":"1.0.0"}}),
                                "project/node_modules/"+name+"/stale.js":"stale"})
    pkg, extra = fixture()
    linked = tar_bytes({"package/package.json": json.dumps(pkg), **extra},
                       links={"package/link":"file.txt", "package/sub/link":"../file.txt"})
    yield install("i ./p.tgz", {**files({"":app}), "project/p.tgz":linked})
    for cmd in ["i", "i ./p.tgz", "i ./p.tgz -D"]:
        data = {**pkg, "bin": "command.js", "scripts": {"install": "exit 72"}}
        yield install(cmd+" --no-bin-links", {**files({"": {**app, "dependencies":{"p":"file:p.tgz"}}}),
                      "project/p.tgz":package_bytes(data, extra={"package/command.js":"#!/bin/sh\r\nexit 0\n"})})
    for cmd, body in product(["i", "i -O ./p.tgz"], [None, b"bad tar", b""]):
        data = files({"": {**app, "dependencies": {"p":"file:p.tgz"}}})
        if body is not None:
            data["project/p.tgz"] = body
        yield install(cmd, data)
    for old in [{}, {"name":"p","version":"1.4.0"}]:
        for cmd in ["i ./p", "i ./p -D", "i ./p -O", "i --no-save ./p", "i ./p --no-package-lock"]:
            for ignored in [False, True]:
                tree = {"":app,"p":pkg}
                if old:
                    tree["node_modules/p"] = old
                data = {**files(tree), "project/p/lib/test.js":"ok", "project/p/stale":"unused",
                        "project/p/.npmrc":"abc=def"}
                if ignored:
                    data["project/p/.gitignore"] = "stale\n"
                yield install(cmd+" --install-links", data)
    for data in [{"files":["lib"]}, {"bin":"bin.js"}, {"os":["linux"],"cpu":["x64"]}]:
        yield install("i --install-links --no-bin-links ./p", {
            **files({"":app, "p":{**pkg,**data}}), "project/p/bin.js":"#!/bin/sh\n",
            "project/p/lib/name":"meaningful", "project/p/extra": "extra"})
    yield from failures(False)


def failures(stale):
    pkg, extra = fixture()
    body = package_bytes(pkg, extra=extra)
    changed = package_bytes(pkg, extra={"package/file.txt": "changed"})
    for alg, cmd, other in product(["sha512", "sha1"], ["ci"] if stale else ["i", "ci", "i --prefer-online"],
                                   [None, changed, b"wrong", b""]):
        data = locked(pkg, body, alg)
        if other is None:
            del data["project/p.tgz"]
        else:
            data["project/p.tgz"] = other
        if stale:
            data["project/node_modules/stale/a"] = "safe"
        yield install(cmd, data)


def check_extract(npm, binary, isolated_env):
    inputs = list(cases())

    def compare(item):
        i, case = item
        a, b = pair(npm, binary, isolated_env, case, "extract-"+str(i))
        if a != b:
            raise AssertionError((i, case, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(inputs)))
    print(f"Local archive installations: {len(inputs)} CLI cases match (exit, streams, files and cache).")
    # After successful lock validation npm ci cleans before extraction. Keep
    # existing modules on failure in vnpm and assert this difference directly.
    kept = {"project/node_modules/stale": ("dir",),
            "project/node_modules/stale/a": ("file", 0o644, b"safe")}
    damaged = list(failures(True))
    for i, case in enumerate(damaged):
        a, b = pair(npm, binary, isolated_env, case, "extract-fail-"+str(i))
        if (a[0] == 0 or a[:3] != b[:3] or kept.keys() & a[3].keys() or
                b[3] != {**a[3], **kept} or any("/content-v2/" in k for k in b[3])):
            raise AssertionError(("failed ci must keep existing files and reject untrusted bytes", case, a, b))
    print(f"Archive failure safety: {len(damaged)} ci module retention differences verified independently.")
