"""test/lib/commands/patch.js update, conflict and marker finalization."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_archive import package_bytes
from check_cli import worker_count
from check_install_cli import sample
from check_install_patch import MODIFY, CREATE, DELETE, DRIFT
from check_install_registry import integrity, package
from check_ls import files
from check_patch_cycle import sequence
from check_reify import install
from check_registry_cli import check_registry_cases
from mock_registry import Reply
from offline_pair import pair


def manifest(name,v,mode):
    pkg = package(name,v)
    extra = {"package/bin.js":"#!/bin/sh\r\nexit 0\n","package/test":"ok"}
    if v!="1.0.0":
        if mode=="conflict":
            extra["package/test"]="new version\n"
        elif mode=="same":
            extra["package/test"]="patched\n"
        elif mode=="missing":
            del extra["package/test"]
        elif mode=="newline":
            extra["package/test"]="ok\n"
        else:
            extra["package/another"]="new file"
    return pkg,package_bytes(pkg,extra=extra)


def registry(name="p",mode="clean"):
    def respond(base,method,path,headers,body):
        if path.endswith(".tgz"):
            v = path.rsplit("/",1)[1][:-4]
            return Reply(manifest(name,v,mode)[1])
        versions = {}
        for v in ["1.0.0","1.1.0","2.0.0"]:
            pkg,blob = manifest(name,v,mode)
            dist = {"tarball":base+"pkg/"+v+".tgz","integrity":integrity(blob)}
            versions[v] = {**pkg,"dist":dist}
        return Reply({"name":name,"dist-tags":{"latest":"2.0.0"},"versions":versions})
    return respond


def project(name="p",selector="@1.0.0",mode="clean",patch=MODIFY,locked="2.0.0",
            path=None,more=None,missing=False):
    path = path or f"patches/{name}@1.0.0.patch"
    rules = {name+selector:path,**(more or {})}
    v = locked or "2.0.0"
    root = {**sample()[0],"dependencies":{name:v}}
    data = files({"":{**root,"patchedDependencies":rules}})
    if not missing:
        data["project/"+path] = patch
    if locked:
        pkg,blob = manifest(name,v,mode)
        pkg.pop("name")
        entry = {**pkg,"resolved":"{URL}pkg/"+v+".tgz","integrity":integrity(blob)}
        doc = {"lockfileVersion":4,"requires":True,"packages":{"":root,"node_modules/"+name:entry}}
        data["project/package-lock.json"] = json.dumps(doc)
    return data


def offline_cases():
    basic = project(locked=None)
    other = project(locked=None,more={"p@2.0.0":"else.patch"})
    for args in ["","p q","p","q","p@1.0.0","@s/p","p@^1","p --to=invalid","p --to=1.0.0",
                 "p --to=v1.0.0","p@1.0.0 --to=2.0.0", "p@1.0.0 --to=2", "@"]:
        for data in [{},{"project/package.json":"bad"},basic,other,project(path="no-version.patch")]:
            yield install("patch update "+args+" --edit-dir=edit",data)


def cases():
    for name,selector,mode in product(["p","@s/p"],["@1.0.0","","@*","@^1"],
                                      ["clean","conflict","same","missing","newline"]):
        data = project(name,selector,mode)
        cmd = f"patch update {name} --to=2.0.0 --edit-dir=edit"
        yield install(cmd,data),registry(name,mode)
    for selector,version in product(["","@^1","@1.0.0","@*","@^2"],["1.0.0","1.1.0","2.0.0",None]):
        yield install("patch update p --edit-dir=edit",project(selector=selector,locked=version)),registry()
    for flag,patch in product([""," --patches-dir=../unsafe"," --patches-dir=other"," --dry-run"," --no-save"],
                              ["",DRIFT,CREATE,DELETE,CREATE+MODIFY,MODIFY]):
        yield install("patch update p --to=2.0.0 --edit-dir=edit"+flag,project(patch=patch)),registry()
    for flags in ["--to=1.0.0","--to=1.1.0","--to=2.0.0","--to=9.0.0","--to=v2.0.0","--to=1.1.0+build"]:
        for data in [project(),project(missing=True),project(locked=None,selector="@^1"),
                     project(more={"p@2.0.0":"else.patch"})]:
            yield install("patch update p@1.0.0 --edit-dir=edit "+flags,data),registry()
    for selector in ["@^1","","@1.0.0"]:
        yield install("patch update p --to=2.0.0 --edit-dir=edit",project(locked=None,selector=selector)),registry()
    for flag in [""," --color=always"," --silent"]:
        for path in ["patches/a b.patch","../outside.patch"]:
            data = project(selector="",path=path,missing=True)
            yield install("i"+flag,data),registry()
        for patch in [DRIFT,MODIFY.replace("-ok","invalid")]:
            yield install("patch update p --to=2.0.0 --edit-dir=edit"+flag,project(patch=patch)),registry()


def resolve(cwd):
    marker = json.loads((cwd/"edit/.npm-patch-update.json").read_text())
    text = (cwd/"edit/test").read_text()
    if marker["name"]!="p" or "<<<<<<< HEAD" not in text or ">>>>>>> theirs" not in text:
        raise AssertionError(("lost conflict markers",marker,text))
    (cwd/"edit/test").write_text("resolved\n")


def cycles(npm,binary,isolated_env):
    for i,selector in enumerate(["@1.0.0","@^1",""]):
        data = project(mode="conflict",selector=selector,locked=None)
        steps = [("patch update p --to=2.0.0 --edit-dir=edit",None),
                 ("patch commit edit",resolve),("patch ls",None),("i --allow-unused-patches",None)]
        obs = sequence(npm,binary,isolated_env,"update-"+str(i),registry(mode="conflict"),install("i",data),steps)
        if "project/package-lock.json" in obs[0][3] or any("project/node_modules" in state for _,_,_,state,_ in obs[:3]):
            raise AssertionError("conflict resolution installed dependencies or saved a premature lock")
        root = json.loads(obs[1][3]["project/package.json"][2])
        rules = root["patchedDependencies"]
        if ("p"+selector in rules)!=(selector!="@1.0.0") or "p@2.0.0" not in rules:
            raise AssertionError(("unexpected selectors after finalize",rules))
        if obs[-1][3]["project/node_modules/p/test"][2]!=b"resolved\n":
            raise AssertionError("conflict resolution failed to apply after commit")
    print("Patch update: 12 conflict, finalize and installation steps match.")


def check_patch_update(npm,binary,isolated_env):
    items = list(offline_cases())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,i)
        if a!=b:
            raise AssertionError((i,c,a,b))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(items)))
    print(f"Patch update offline: {len(items)} CLI cases match.")
    check_registry_cases("patch_update",list(cases()),npm,binary,isolated_env)
    cycles(npm,binary,isolated_env)
