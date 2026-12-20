"""Arborist reify moveBackRetiredUnchanged and handleOptionalFailure on real trees."""

import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json

from check_archive import package_bytes
from check_cli import worker_count
from check_extract import fixture, locked
from check_install_cli import sample, with_lock
from check_ls import files
from check_reify import install, pair


def optionals():
    pkg, extra = fixture()
    body = package_bytes(pkg,extra=extra)
    changed = package_bytes(pkg,extra={"package/file.txt":"changed"})
    for cmd, kind, existing in product(["i","ci","i --no-save","i --omit=optional","prune","dedupe"],
                                       [None,changed,b"wrong",b"",body],[False,True]):
        tree = locked(pkg,body)
        doc = json.loads(tree["project/package-lock.json"])
        root = doc["packages"][""]
        root["optionalDependencies"] = root.pop("dependencies")
        doc["packages"]["node_modules/p"]["optional"] = True
        tree["project/package.json"] = json.dumps(root)
        tree["project/package-lock.json"] = json.dumps(doc)
        if kind is None:
            del tree["project/p.tgz"]
        else:
            tree["project/p.tgz"] = kind
        if existing:
            tree.update(files({"node_modules/p":{"name":"p","version":"1.0.0"}}))
            tree["project/node_modules/p/old"] = "stale"
        yield install(cmd,tree)


def nested(mode="same",old=True,with_bin=False,third=False):
    app, *_ = sample()
    q = {"name":"q","version":"2.1.0"}
    if with_bin:
        q["bin"] = {"sub":"run"}
    r = {"name":"r","version":"1.0.0"}
    p = {"name":"p", "version":"1.1.0", "dependencies":{"q":"file:q.tgz"}}
    if third:
        q["dependencies"] = {"r":"file:r.tgz"}
    if mode == "remove":
        p.pop("dependencies")

    def meta(node,body):
        sri = "sha512-"+base64.b64encode(hashlib.sha512(body).digest()).decode()
        return {**node,"resolved":"file:"+node["name"]+".tgz","integrity":sri}

    root = {**app,"dependencies":{"p":"file:p.tgz"}}
    pp = "node_modules/p"
    qq = pp+"/node_modules/q"
    rr = qq+"/node_modules/r"
    pkgs = {"":root}
    tree = files({"":root})
    for loc,item in [(pp,p),(qq,q),(rr,r)]:
        if loc == rr and not third:
            continue
        extra = {"package/run":"#!/bin/sh\necho hi\n"} if loc == qq else {}
        body = package_bytes(item,extra=extra)
        tree["project/"+item["name"]+".tgz"] = body
        if loc == pp or mode != "remove":
            pkgs[loc] = meta(item,body)
    if old:
        tree.update(files({pp:{**p,"version":"1.0.0"}}))
        tree["project/"+pp+"/marker"] = "parent"
        if mode != "add":
            old_q = {**q,"version":"1.0.0" if mode == "change" else q["version"]}
            if mode == "same":
                old_q.update({"_resolved":"file:q.tgz","_integrity":pkgs[qq]["integrity"]})
            tree.update(files({qq:old_q}))
            tree["project/"+qq+"/marker"] = "child"
            if with_bin:
                tree["project/"+qq+"/run"] = "#!/bin/sh\necho hi\n"
            if third:
                tree.update(files({rr:{**r,"_resolved":"file:r.tgz","_integrity":pkgs.get(rr,{}).get("integrity","")}}))
                tree["project/"+rr+"/marker"] = "third"
    return with_lock(tree,{**app,"lockfileVersion":3,"requires":True,"packages":pkgs})


def nest_cases():
    for mode,old,third,cmd in product(["same","change","add","remove"],[True,False],[False,True],
                                      ["i","ci","i --no-save","prune"]):
        yield install(cmd+" --install-strategy=nested",nested(mode,old,False,third))
    for mode,third,bin_link in product(["same","change","remove"],[True,False],[True,False]):
        links = {"project/node_modules/p/node_modules/.bin/sub":"../q/run"} if bin_link else {}
        yield install("i --install-strategy=nested",nested(mode,True,True,third),links=links)


def branches():
    for name, with_r, cmd in product(["p","q","r"], [False,True], ["i","i --no-save","ci","prune"]):
        if name == "r" and not with_r:
            continue
        data = nested("same",False,False,with_r)
        lock = json.loads(data["project/package-lock.json"])
        root = lock["packages"][""]
        root["optionalDependencies"] = root.pop("dependencies")
        data["project/package.json"] = json.dumps(root)
        for key,pkg in lock["packages"].items():
            if key:
                pkg["optional"] = True
        data["project/package-lock.json"] = json.dumps(lock)
        data["project/"+name+".tgz"] = b"invalid"
        yield install(cmd+" --install-strategy=nested",data)


def cases():
    yield from optionals()
    yield from nest_cases()
    yield from branches()


def check_retention(npm, binary, isolated_env):
    group = list(cases())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"retention-"+str(i))
        if a != b:
            raise AssertionError((i,c,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(group)))
    print(f"Nested and optional installs: {len(group)} CLI cases match (exit, streams, files and cache).")
