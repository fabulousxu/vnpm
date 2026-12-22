"""Install, ci and update with a synthetic registry and a same-port TCP sandbox."""

import base64
import hashlib
from itertools import product
import json
from pathlib import Path
import shutil
import tempfile

from check_archive import package_bytes
from check_install_cli import sample, with_lock
from check_ls import files
from check_registry_cli import check_registry_cases, pair
from check_reify import install
from mock_registry import Registry, Reply, run_cli
from test_ports import guard


def package(name="p",version="1.0.0",**other):
    return {"name":name,"version":version,"license":"MIT","funding":"https://example.invalid",**other}


def archive(pkg):
    return package_bytes(pkg,extra={"package/bin.js":"#!/bin/sh\r\nexit 0\n","package/test":"ok"})


def integrity(blob,alg="sha512"):
    return alg+"-"+base64.b64encode(hashlib.new(alg,blob).digest()).decode()


def route(pkg=None,alg="sha512",url="{URL}p/-/p-1.0.0.tgz",status=200,malformed=False,
          doc_cache="no-store",tar_cache="no-store",bad=False):
    pkg = pkg or package()
    blob = archive(pkg)
    name, version = pkg["name"],pkg["version"]

    def respond(base,method,path,headers,body):
        if path.split("?")[0].endswith(".tgz"):
            if status != 200:
                return Reply({"error":"test tarball failure"},status)
            data = archive({**pkg,"test":"another"}) if bad else blob
            return Reply(data,headers={"cache-control":tar_cache})
        if malformed:
            return Reply({"error":"not found"},404)
        dist = {"tarball":url.replace("{URL}",base)}
        if alg == "sha1":
            dist["shasum"] = hashlib.sha1(blob).hexdigest()
        elif alg:
            dist["integrity"] = integrity(blob,alg)
        doc = {"name":name,"dist-tags":{"latest":version},"versions":{version:{**pkg,"dist":dist}}}
        return Reply(doc,headers={"cache-control":doc_cache})
    return respond


def lock(deps=None,pkg=None,kind="dependencies",url="{URL}p/-/p-1.0.0.tgz",alg="sha512"):
    app, *_ = sample()
    pkg = pkg or package()
    name = pkg["name"]
    root = {**app,kind:deps or {name:"^1"}}
    entry = {k:v for k,v in pkg.items() if k!="name"}
    if url:
        entry["resolved"] = url
    if alg:
        entry["integrity"] = integrity(archive(pkg),alg)
    if kind=="optionalDependencies":
        entry["optional"] = True
    return with_lock(files({"":root}),{**app,"lockfileVersion":3,"requires":True,
        "packages":{"":root,"node_modules/"+name:entry}})


def multiple(kind):
    docs = {"p":package("p",dependencies={"q":"1"}), "q":package("q",dependencies={"r":"^1"}),
            "r":package("r")}
    if kind == "optional":
        docs["p"] = package("p",optionalDependencies={"q":"1"})
    if kind == "peer":
        docs["p"] = package("p",peerDependencies={"q":"^1"})
    if kind == "nested":
        docs["p"] = package("p",dependencies={"q":"1","r":"^1"})

    def respond(base,method,path,headers,body):
        name = path[1:].split("/")[0]
        pkg = docs[name]
        blob = archive(pkg)
        if path.endswith(".tgz"):
            return Reply(blob)
        dist = {"tarball":base+name+"/-/pkg.tgz","integrity":integrity(blob)}
        return Reply({"name":name,"dist-tags":{"latest":"1.0.0"},"versions":{"1.0.0":{**pkg,"dist":dist}}})
    return respond


def cases():
    app, *_ = sample()
    plain = files({"":app})
    use = files({"":{**app,"dependencies":{"p":"^1"}}})
    for name,alg in product(["p","@scope/p"], ["sha512","sha1",None]):
        serve = route(package(name),alg)
        for flag in [""," -D"," -O"," --save-exact"," --save-peer"," --no-save"," --prefer-online",
                     " --omit-lockfile-registry-resolved"," --lockfile-version=2", " --package-lock-only"]:
            yield install("i "+name+flag, plain),serve
        for spec in [name+"@1",name+"@latest",name+"@^1",name+"@1.0.0","alias@npm:"+name+"@1"]:
            yield install("i "+spec, plain),serve
    for cmd,alg in product(["i","up","up p","prune","dedupe","ci","i --offline","i --prefer-offline"],
                           ["sha512","sha1",None]):
        yield install(cmd,lock(alg=alg)),route(alg=alg)
    for cmd,alg in product(["i", "ci","i --omit-lockfile-registry-resolved"], ["sha512",None]):
        yield install(cmd,lock(url=None,alg=alg)),route()
    for cmd in ["i", "i --no-bin-links", "i --umask=077", "i --no-save", "up", "i -D p@^1","i ./missing.tgz"]:
        for extra in [{},{"bin":{"p":"bin.js"}},{"deprecated":"use another version"}]:
            yield install(cmd,use),route(package(**extra))
    for cmd in ["i p", "i alias@npm:p", "i p@1 --prefer-online", "i p --omit=optional","i p --dry-run"]:
        for cache in ["no-store","public, max-age=3600"]:
            yield install(cmd,plain),route(doc_cache=cache,tar_cache=cache)
    for option in ["", "--allow-remote=none","--allow-remote=root","--allow-remote=all"]:
        for src in ["p@{URL}p.tgz", "{URL}p.tgz"]:
            yield install("i "+src+" "+option,plain),route()
        for cmd in ["i","ci"]:
            yield install(cmd+" "+option,lock(deps={"p":"{URL}p/-/p-1.0.0.tgz"})),route()
            yield install(cmd+" "+option+" --registry={URL}npm/",lock()),route()
    for url,rule in [("http://127.0.0.1:1/old/p.tgz","http://127.0.0.1:1/old"),
                     ("http://127.0.0.1:1/path/p.tgz","always"),
                     ("http://127.0.0.1:1/path/p.tgz","127.0.0.1"),
                     ("{URL}prefix/p.tgz","always"),("{URL}prefix/p.tgz","never"),
                     ("{URL}prefix2/p.tgz","never")]:
        for cmd in ["i","ci"]:
            yield install(cmd+" --registry={URL}prefix/ --replace-registry-host="+rule,lock(url=url)),route()
    for cmd in ["i","ci"]:
        for kind in ["dependencies", "optionalDependencies"]:
            for failure in [route(bad=True),route(status=404),route(status=403),route(status=500)]:
                yield install(cmd,lock(kind=kind)),failure
    for cmd in ["i p", "i p@2", "i p --offline","i p --allow-registry=none"]:
        yield install(cmd,plain),route()
        yield install(cmd,plain),route(malformed=True)
    deprecated = package(deprecated="caution\nsecond")
    for cmd in ["i p","i alias@npm:p","i --color=always p","i --dry-run p","i --loglevel=error p","i --silent p"]:
        yield install(cmd,plain),route(deprecated)
    for cmd in ["i","ci"]:
        yield install(cmd,lock(pkg=deprecated)),route(deprecated)
    yield install("i ./p",files({"":app,"p":deprecated})),route(deprecated)
    for old,new in product(["sha1","sha512",None],["sha1","sha512",None]):
        yield install("i",lock(url=None,alg=old)),route(alg=new)
    for cmd,(a,b) in product(["i","ci"],[("sha1","sha1"),("sha512","sha512"),("sha512","sha1")]):
        yield conflict(cmd,a,b)
    kinds = ["prod","peer","nested","optional"]
    for cmd,kind in product(["i p","i","i --install-strategy=nested","i p --package-lock-only",
                             "i --omit=optional","i p --dry-run"],kinds):
        yield install(cmd+" --maxsockets=1",use),multiple(kind)
    deps = [{"p":"1","r":"1"},{"q":"1","p":"1"},{"p":"1","q":"1","r":"1"}]
    for root,kind,strategy in product(deps,kinds,["hoisted","nested","shallow"]):
        data = files({"":{**app,"dependencies":root}})
        yield install("i --install-strategy="+strategy+" --maxsockets=1",data),multiple(kind)


def conflict(cmd,old,new):
    data = lock(url=None,alg=old)
    key = "project/package-lock.json"
    data[key] = data[key].replace(integrity(archive(package()),old),integrity(b"not the package",old))
    return install(cmd,data),route(alg=new)


def independent_claims(npm,binary,isolated_env):
    for cmd in ["i","ci"]:
        c,serve = conflict(cmd,"sha1","sha512")
        a,b = pair("install_registry",("conflict-"+cmd,(c,serve)),npm,binary,isolated_env)
        if (a[0] != 0 or b[0] != 1 or b"EINTEGRITY" not in b[2] or a[4] != b[4] or
                [r[1] for r in a[4]] != ["/p","/p/-/p-1.0.0.tgz"] or
                not any("/content-v2/" in k for k in a[3]) or "project/node_modules/p/test" not in a[3] or
                any(k.startswith(("cache/_cacache","project/node_modules")) for k in b[3]) or
                any(b[3][k][2] != raw.encode() for k,raw in c.files.items())):
            raise AssertionError(("manifest must not supersede the lock digest",cmd,a,b))
    print("Install integrity: two additional digest conflicts rejected before cache and tree publication.")


def changed_source(npm,binary,isolated_env):
    app, *_ = sample()
    start = archive(package())
    changed = archive(package(marker="different"))
    for cmd,count in [("i {URL}p.tgz",2), ("i p@{URL}p.tgz",1), ("i",1)]:
        def serve(*_):
            return Reply(start if len(server.requests) <= count else changed)
        with Registry(serve) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            data = files({"":app if cmd!="i" else {**app,"dependencies":{"p":server.url+"p.tgz"}}})
            c = install(cmd+" --allow-remote=all",data)
            results = []
            for exe in [["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[binary]]:
                base = Path(td)/"fixture"
                proc = run_cli(server,base,c,guard([server.server.server_port],exe),isolated_env)
                results.append(proc.result())
                shutil.rmtree(base)
            a,b = results
            if (a[0] != 0 or b[0] != 1 or b"EINTEGRITY" not in b[2] or
                    len(a[4]) != count+1 or b[4] != a[4]+[a[4][-1]] or
                    b"different" not in a[3]["project/node_modules/p/package.json"][2] or
                    any("/content-v2/" in k or "/index-v5/" in k or k.startswith("project/node_modules") for k in b[3]) or
                    b[3]["project/package.json"][2] != data["project/package.json"].encode() or
                    "project/package-lock.json" in b[3]):
                raise AssertionError(("no-store archive changed before extraction",cmd,a,b))
    print("Install integrity: three changing no-store sources retried and rejected without caching content.")


def check_install_registry(npm, binary, isolated_env):
    check_registry_cases("install_registry", list(cases()),npm,binary,isolated_env)
    independent_claims(npm,binary,isolated_env)
    changed_source(npm,binary,isolated_env)


def check_registry_source(npm,env,binary):
    from check_data import check_values
    items = []
    for source,registry,rule,names in product(
        ["https://registry.npmjs.org/p/-/p.tgz", "http://local.invalid:8000/pkg/p.tgz?x=1",
         "https://old.invalid:8443/v1/p.tgz", "https://old.invalid:8443/v10/p.tgz",
         "https://old.invalid/v1/p.tgz", "http://local.invalid:8000/pkg2/p.tgz",
         "https://mirror.invalid/pkg/p.tgz", "https://mirror.invalid/p.tgz",
         "https://old.invalid:8443/v1", "https://old.invalid:8443/v1/",
         "https://old.invalid:8443/v1/p.tgz?query=x", "http://old.invalid:8443/v1/b/p.tgz"],
        ["http://local.invalid:8000/pkg/", "https://mirror.invalid/", "https://mirror.invalid/pkg",
         "https://mirror.invalid:9001/v1/mirror/"],
        ["npmjs","never","always","old.invalid","http://old.invalid:8443/v1","https://mirror.invalid/pkg",
         "https://old.invalid:8443/v1/", "https://old.invalid:8443/v1/b"],
        [[],["p"],["@s/a"],["p","@s/a"]]):
        items.append(json.dumps(dict(source=source,registry=registry,rule=rule,names=names,
                                     scoped="https://mirror.invalid/pkg/")))
    check_values(npm, env, binary, "registrySource", items, """
    const { registryResolved, isRegistryResolvedTarball } =
      require('./workspaces/arborist/lib/registry-resolved.js')
    console.log(JSON.stringify(inputs.map(input => {
      const {source,registry,rule,names,scoped} = JSON.parse(input)
      const opts = {registry, replaceRegistryHost: rule === 'npmjs' ? 'registry.npmjs.org' : rule, '@s:registry':scoped}
      const edgesIn = names.map(name => ({name,spec:'^1',valid:true,from:{isProjectRoot:true}}))
      const node = {resolved:source,edgesIn}
      return [registryResolved(source,opts), isRegistryResolvedTarball(node,opts)]
    })))
    """)
