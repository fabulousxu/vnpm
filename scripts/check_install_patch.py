"""Reify declared patches against loopback archives. Mirrors arborist/test/patch.js."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_install_registry import integrity, lock, package, route
from check_install_cli import sample
from check_ls import files
from check_registry_cli import check_registry_cases
from check_reify import install


MODIFY = "--- a/test\n+++ b/test\n@@ -1 +1 @@\n-ok\n\\ No newline at end of file\n+patched\n"
CREATE = "--- /dev/null\n+++ b/lib/new.js\n@@ -0,0 +1,2 @@\n+one\n+two\n"
DELETE = "--- a/bin.js\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-#!/bin/sh\n-exit 0\n"
DRIFT = MODIFY.replace("-ok","-old")


def project(text,selector="p",kind="dependencies",locked=False,pkg=None):
    app,*_ = sample()
    path = "patches/test.patch"
    pkg = pkg or package()
    root = {**app,kind:{pkg["name"]:"1"},"patchedDependencies":{selector:path}}
    data = lock(pkg=pkg,kind=kind) if locked else {}
    return {**data, **files({"":root}),"project/"+path:text}


def recorded(text,previous=MODIFY):
    data = project(text,locked=True)
    name = "project/package-lock.json"
    doc = json.loads(data[name])
    doc["lockfileVersion"] = 4
    doc["packages"]["node_modules/p"]["patched"] = {
        "path":"patches/test.patch", "integrity":integrity(previous.encode())}
    data[name] = json.dumps(doc)
    return data


def cases():
    for patch,cmd in product(["", "plain text", MODIFY, CREATE, DELETE, MODIFY+CREATE+DELETE,
                             CREATE+MODIFY, DRIFT, MODIFY.replace("b/test","b/missing"), CREATE.replace("lib/new.js","test"),
                             DELETE.replace("a/bin.js","a/missing"), DELETE.replace("-exit 0","-other"),
                             CREATE.replace("b/lib/new.js","b/../escape"), CREATE.replace("b/lib/new.js","{BASE}/unsafe"),
                             MODIFY.replace("-ok","wrong"), CREATE+DRIFT],
                             ["i","i --ignore-patch-failures","i --package-lock-only"]):
        yield install(cmd,project(patch)), route()
    for selector,cmd in product(["p@1.0.0","p@^1","p@*","p@2"], ["i","prune","i --allow-unused-patches","ci"]):
        yield install(cmd,project(MODIFY,selector,locked=True)),route()
    for src in ["@scope/p","p"]:
        pkg = package(src,bin={"x":"bin.js"})
        for text,cmd in product([CREATE, MODIFY, DRIFT, DELETE],["i", "i --no-save","i --ignore-patch-failures"]):
            yield install(cmd,project(text,src+"@1.0.0",pkg=pkg)),route(pkg)
    for kind,patch in product(["optionalDependencies","dependencies"],[DRIFT,CREATE+DRIFT,MODIFY]):
        yield install("i",project(patch,kind=kind)),route()
        yield install("i",{**project(patch,kind=kind),"project/.npmrc":"ignore-patch-failures=true\n"}),route()
    for cmd,patch in product(["ci","ci --dry-run","ci --package-lock-only","i","i --ignore-patch-failures",
                              "prune","i --lockfile-version=3"],[MODIFY,CREATE,DRIFT,CREATE+MODIFY]):
        yield install(cmd,recorded(patch)),route()
        yield install(cmd,recorded(patch,patch)),route()
    for cmd,patch in product(["i","i --ignore-patch-failures"], [MODIFY,DRIFT,DELETE,CREATE]):
        case = install(cmd,project(patch))
        case.env["npm_config_ignore_patch_failures"] = "true"
        yield case,route()


def check_install_patch(npm,binary,isolated_env):
    check_registry_cases("install_patch",list(cases()),npm,binary,isolated_env)
