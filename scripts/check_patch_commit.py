"""test/lib/commands/patch.js commit, markers and metadata-only finalization."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_archive import package_bytes
from check_cli import worker_count
from check_install_cli import sample
from check_install_patch import MODIFY, recorded
from check_install_registry import integrity, package, route
from check_ls import files
from check_reify import install
from check_registry_cli import check_registry_cases, pair as registry_pair
from mock_registry import Reply, compare_results
from offline_pair import pair


def edit(extra=None,pkg=None,root=None,omit=()):
    pkg = pkg or package()
    original = {"package.json":json.dumps(pkg),"bin.js":"#!/bin/sh\r\nexit 0\n", "test":"ok"}
    if root is None:
        root = files({"":{**sample()[0],"dependencies":{pkg["name"]:"^1"}}})
    edited = {**original,**(extra or {})}
    return {**root,**{"project/edit/"+k:v for k,v in edited.items() if k not in omit}}


def offline_cases():
    for cmd in ["patch commit","patch commit edit bad","patch commit not-there","patch commit edit"]:
        for fs in [{},{"project/edit/package.json":"bad"},files({"edit":{"name":"p"}}),
                   files({"edit":{"version":"1.2.3"}}),edit({".npm-patch-update.json":"{bad"}),
                   edit({"test":"a"})]:
            yield install(cmd,fs)


def cases():
    for name in ["p","@x/p"]:
        pkg = package(name)
        changed = json.dumps({**pkg,"changed":True})
        for flag,extra in product([""," --keep-edit-dir"],
                                  [{},{"package.json":changed},{"test":"changed\n"},{"test":"changed\t\n"},
                                   {"test":"中\n\n","a/b/c":"😀","bin.js":"#!/bin/sh\r\necho hello\r\n"},
                                   {"package.json":changed,"test":"x"},
                                   {"empty":"","c":"a\r\nb\r\n","a":"A\n","a1.js":"\x00a\n"},
                                   {"node_modules/foo/abc":"ignored","inner/node_modules/a/test":"ignored"},
                                   {"inner/package.json":"{}"}]):
            yield install("patch commit edit"+flag,edit(extra,pkg)),route(pkg)
        for flags in ["--keep-edit-dir","--package-lock-only","--no-save","--no-package-lock","--dry-run",
                      "--silent","--patches-dir=other","--patches-dir='./p dir'","--patches-dir=../p",
                      "--patches-dir=./nested/../other","--lockfile-version=4","--no-bin-links"]:
            yield install("patch commit edit "+flags,edit({"lib/new":"x\n"},pkg,omit=["test"])),route(pkg)
        for opts in [dict(status=404),dict(status=403),dict(malformed=True),dict(alg="sha1"),
                     dict(alg=None),dict(bad=True),dict(doc_cache="max-age=3600"),dict(tar_cache="max-age=3600")]:
            yield install("patch commit edit",edit({"test":"after\n"},pkg)),route(pkg,**opts)
        yield install("patch commit edit --keep-edit-dir",edit({".git/config":"ignored"},pkg)),route(pkg)
    for old,remove in product(["p@0.9.0","p","q@1.0.0"], ["p@0.9.0","q@1.0.0","p@1.0.0",None,"p",4]):
        root = {**files({"":{**sample()[0],"dependencies":{"p":"^1"},"patchedDependencies":{old:"old.patch"}}}),
                "project/old.patch":MODIFY}
        marker = json.dumps({"name":"p","removeKey":remove})
        data = edit({"test":"new\n",".npm-patch-update.json":marker},root=root)
        yield install("patch commit edit",data),route()
    for marker in [None,{}, {"name":"q","removeKey":"p"}, {"name":"p"}, {"name":"q"}]:
        data = edit({"test":"new\n",".npm-patch-update.json":json.dumps(marker)},root=recorded(MODIFY))
        yield install("patch commit edit --allow-unused-patches",data),route()
    for flag in ["", " --allow-unused-patches", " --package-lock-only"," --keep-edit-dir"]:
        yield install("patch commit edit"+flag,edit({"test":"new"},root=files({"":sample()[0]}))),route()


def check_diff_symlink(npm, binary, isolated_env):
    # test/lib/utils/patch-diff.js, non-file entries like symlinks are skipped.
    # Keep the symlink and its target inside the disposable fixture.
    pkg = package()
    archive = package_bytes(pkg, extra={"package/real.js": "a\n"})

    def serve(base, method, path, headers, body):
        if path == "/p/-/p-1.0.0.tgz":
            return Reply(archive)
        if path != "/p" or method != "GET":
            raise AssertionError(("unexpected patch diff request", method, path))
        dist = {"tarball": base + "p/-/p-1.0.0.tgz", "integrity": integrity(archive)}
        return Reply({"name": "p", "dist-tags": {"latest": "1.0.0"},
                      "versions": {"1.0.0": dict(pkg, dist=dist)}})

    data = edit({"real.js": "b\n"}, pkg, omit=["test", "bin.js"])
    data["project/orig/real.js"] = "a\n"
    item = install("patch commit edit --keep-edit-dir", data,
                   links={"project/edit/link.js": "../orig/real.js"})
    a, b = registry_pair("patch_commit", ("diff-symlink", (item, serve)), npm, binary, isolated_env)
    compare_results("patch-diff skips symlink", a, b)
    patches = [entry[2] for name, entry in a[3].items()
               if entry[0] == "file" and name.startswith("project/patches/") and name.endswith(".patch")]
    if (a[0] or len(patches) != 1 or b"link.js" in patches[0]
            or not all(part in patches[0] for part in (b"--- a/real.js", b"+++ b/real.js", b"-a\n+b\n"))
            or a[3].get("project/edit/link.js") != ("link", "../orig/real.js")):
        raise AssertionError(("unexpected symlink patch", a[:3], patches))


def check_patch_commit(npm,binary,isolated_env):
    items = list(offline_cases())

    def check(item):
        i,case = item
        a,b = pair(npm,binary,isolated_env,case,i)
        if a!=b:
            raise AssertionError((i,case,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check,enumerate(items)))
    print(f"Patch commit offline: {len(items)} CLI cases match.")
    check_registry_cases("patch_commit",list(cases()),npm,binary,isolated_env)
    check_diff_symlink(npm, binary, isolated_env)
