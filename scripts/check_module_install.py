"""Arborist build-ideal-tree project module, lock hashes and physical installation."""

import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json
import re

from check_archive import package_bytes
from check_cli import Case, worker_count
from check_install_cli import with_lock
from check_install_registry import integrity, route
from check_ls import files
from check_registry_cli import check_registry_cases
from check_reify import pair
from reference import BIN
from check_transform_cli import a,b,cjs,esm,module,root

app = dict(root,dependencies={"a":"file:a.tgz"})
link = dict(root,dependencies={"a":"file:a"})
add = "return {dependencies:{b:'file:b.tgz'}}"
nothing = "return pkg"
trace = """const fs=require('fs')
fs.appendFileSync("trace","load\\n")
exports.transformManifest=(pkg,ctx)=>{
  fs.appendFileSync("trace",ctx.extensionPoint+" "+pkg.name+":"+Object.keys(pkg).join(",")+"\\n")
  if(pkg.name==='a')return {dependencies:{b:'file:b.tgz'}}
  return pkg
}"""


def sri(code,fmt="cjs"):
    return "sha512-"+base64.b64encode(hashlib.sha512(("npm-extension:v1:"+fmt+"\n"+code).encode()).digest()).decode()


def initial(code, *, project=app, dep=a, path=cjs, extra=None):
    packages = files({"":project,"a":dep,"b":b})
    data = {"project/a.tgz":package_bytes(dep),"project/b.tgz":package_bytes(b)}
    if code is not None:
        data[path] = code
    return packages | data | (extra or {})


def command(cmd,data):
    return Case(cmd+" --json --no-audit", files=data,env={"UV_THREADPOOL_SIZE":"1"})


def plain():
    for cmd,src in product(["i","i --dry-run","i --package-lock-only","i --no-save","i --no-package-lock",
                            "up","up a","prune","dedupe","find-dupes","rm a", "i --install-strategy=linked"],
                           [module(add),module(nothing), module("return {optionalDependencies:{b:'file:b.tgz'}}"),
                            module("return {peerDependencies:{b:'file:b.tgz'}}"),trace]):
        yield command(cmd,initial(src))
    for flags,src in product([""," --ignore-scripts"," --ignore-extension"," --no-ignore-extension",
                              " --ignore-extension --ignore-scripts"," --ignore-scripts --no-ignore-extension",
                              " --lockfile-version=1"," --lockfile-version=2"," --lockfile-version=3",
                              " --lockfile-version=4"," --install-strategy=nested"," --install-links",
                              " --strict-allow-scripts"],[module(add),module("throw Error('bad')"), trace]):
        yield command("i"+flags,initial(src))
    for project,cmd in product([link,dict(root,dependencies={}),dict(root,optionalDependencies=app["dependencies"]),
                                dict(root,devDependencies=app["dependencies"]),dict(root,dependencies={"a":"file:a.tgz","b":"file:b.tgz"})],
                               ["i", "i --install-links","i --package-lock-only"]):
        for body in [nothing, "return {dependencies:{}}", "return {scripts:{preinstall:'never'}}"]:
            yield command(cmd,initial(module(body),project=project))
    for cmd,fmt in product(["i", "i --package-lock-only","i --ignore-scripts","up"],
                           ["cjs","nested","mjs","default"]):
        path = cjs if fmt in ("cjs","nested") else esm
        code = module(add,fmt)
        yield command(cmd,initial(code,path=path))
        yield command(cmd+" --extension-file=rules/tool"+path[-4:],initial(code,path="project/rules/tool"+path[-4:]))


def errors():
    for src,cmd in product(["","exports.transformManifest=0", "throw new Error('load')",
                            module("throw Error('transform')"),module("return Promise.resolve(pkg)"),
                            module("return {version:'x'}"),module("return {optionalDependencies:{p:1}}"),
                            module("return {dependencies:null}"),module("return 0")],
                           ["i","i --package-lock-only","i --dry-run","i --install-strategy=linked",
                            "i --ignore-extension","up","i --silent"]):
        yield command(cmd,initial(src))
    for flags,cmd in product([" --extension-file=outside.js"," --extension-file=missing.cjs",
                              " --extension-file=../missing.mjs"," --extension-file=.npm-extension.mjs",""],
                             ["i","up","i --ignore-extension"]):
        yield command(cmd+flags,initial(module(nothing),extra={esm:module(add,"mjs")}))


def combined():
    rules = [{"a":{"dependencies":{"b":"file:b.tgz"}}},
             {"a@1":{"peerDependencies":{"b":"file:b.tgz"}}},
             {"a":{"optionalDependencies":{"b":"file:b.tgz"}}},
             {"a":{},"a@1":{}},{"a":{"scripts":{}}},{"a@next":{}},{}]
    for rule,body in product(rules,[nothing,add,"return {dependencies:{}}","throw Error('first')"]):
        pkg = dict(app,packageExtensions=rule)
        for dep in [a,dict(a,dependencies={"b":"file:b.tgz"})]:
            yield command("i",initial(module(body),dep=dep,project=pkg))


def cases():
    yield from plain()
    yield from errors()
    yield from combined()


def locked(old,current,applied=True,*,installed=False):
    data = initial(current)
    root_entry = dict(app)
    if old is not None:
        root_entry["npmExtensionHash"] = sri(old)
    def entry(name):
        return {"version":"2.0.0" if name=="b" else "1.0.0","resolved":"file:"+name+".tgz",
                "integrity":integrity(data["project/"+name+".tgz"])}
    node = entry("a")
    entries = {"":root_entry,"node_modules/a":node}
    if applied:
        node.update(dependencies={"b":"file:b.tgz"},npmExtensionApplied={
            "extensionPoint":"transformManifest","dependencies":["b"]})
        entries["node_modules/b"] = entry("b")
    if installed:
        data.update(files({"node_modules/a":a}))
        if applied:
            data.update(files({"node_modules/b":b}))
    return with_lock(data,{"name":app["name"],"version":"1.0.0","lockfileVersion":4,"requires":True,"packages":entries})


def lock_cases():
    repair = module(add)
    inert = module(nothing)
    failure = module("throw Error('bad probe')")
    for cmd in ["i", "i --package-lock-only", "i --ignore-extension","i --ignore-scripts",
                "i --no-save", "i --dry-run", "up a","up","ci","ci --ignore-scripts","ci --package-lock-only"]:
        for old,current,applied in [(repair,repair,True),(repair,inert,True),(repair,None,True),
                                    (inert,repair,False),(inert,None,False),(inert,inert,False),
                                    (None,repair,False),(None,None,True),(repair,failure,True),
                                    (inert,failure,False),(failure,failure,False)]:
            for installed in [False,True]:
                # Upstream starts its actual scan and build concurrently.
                # Detect the cases that start fetching an archive as another
                # branch rejects the same package already on disk.
                pending = installed and current == failure and (
                    cmd == "up" or (cmd == "up a" and (old == current or applied)) or
                    (cmd in ("i","i --no-save","i --dry-run") and applied))
                yield command(cmd,locked(old,current,applied,installed=installed)),pending


def stale():
    for c,_ in lock_cases():
        yield c


def workspaces():
    work = dict(app,workspaces=["packages/*"])
    member = {"name":"member","version":"1.0.0"}
    for cmd,src in product(["i", "up", "i --ignore-scripts","i --ignore-extension", "i --package-lock-only","i -w member"],
                           [None, module(add), module(nothing)]):
        for where in [esm,cjs]:
            other = files({"packages/member":member}) | {where.replace("project/","project/packages/member/"):
                "throw Error('must not run a nested extension')"}
            yield command(cmd,initial(src,project=work,extra=other))


def synthetic_registry(pkg):
    serve = {"/a":route(pkg,url="{URL}a/-/a-1.0.0.tgz"),
             "/b":route(b,url="{URL}b/-/b-2.0.0.tgz")}
    def send(url,method,path,headers,body):
        return serve["/"+path.split("/")[1]](url,method,path,headers,body)
    return send


def registry_cases():
    for cmd,body in product(["i", "i --package-lock-only","i --install-strategy=linked","up","i --dry-run",
                             "i --ignore-extension","i --strict-allow-scripts"],
                            [nothing, "return {dependencies:{b:'2'}}", "return {peerDependencies:{b:'*'}}",
                             "return {optionalDependencies:{b:'2'}}", "return {dependencies:{}}",
                             "return {peerDependencies:{b:'2'},peerDependenciesMeta:{b:{optional:true}}}",
                             "return {version:'99'}", "throw Error('bad input')"]):
        for dep in [a,dict(a,dependencies={"b":"2"})]:
            yield command(cmd,files({"":root})|{cjs:module(body)}),synthetic_registry(dep)


TAG = (b"Signature: 8a477f597d28d172789f06886806bc55\n"
       b"# This file is a cache directory tag created by cacache.\n"
       b"# For information about cache directory tags, see https://bford.info/cachedir/\n")


def rejected(i,c,ref,actual):
    raw = BIN.parent / "rejected-extension-raw"
    raw.mkdir(exist_ok=True)
    (raw/f"{i}.txt").write_text(repr((c,ref,actual))+"\n")
    # Only the temporary work started by the original CLI may differ.
    # In particular require that neither side changed the installed tree.
    if ref[:3] != actual[:3] or ref[0]!=1 or b"ENPMEXTENSIONTHROW" not in ref[2]:
        raise AssertionError(("extension rejection",i,c,ref,actual))
    clean = actual[3]
    if any(k.startswith("cache/") for k in clean):
        raise AssertionError(("wrote cache after refusal",i,clean))
    project = {k:v for k,v in clean.items() if k.startswith("project/") and v[0]!="dir"}
    original = {k:("file",0o644,v if isinstance(v,bytes) else v.encode()) for k,v in c.files.items()}
    if project != original:
        raise AssertionError(("modified project after refusal",i,project,original))
    # The reference exits while creating a random cacache extraction directory.
    # Require its tag, exactly one such directory and, when present, the
    # exact package.json from the only archive it could already be reading.
    tmp = [k for k in ref[3] if re.fullmatch("cache/_cacache/tmp/[A-Za-z0-9]{6}",k)]
    if len(tmp)!=1:
        raise AssertionError(("pending extraction",i,ref))
    extra = {"cache/_cacache":("dir",),"cache/_cacache/CACHEDIR.TAG":("file",0o644,TAG),
             "cache/_cacache/tmp":("dir",),tmp[0]:("dir",)}
    manifest = tmp[0]+"/package.json"
    if manifest in ref[3]:
        extra[manifest] = ("file",0o644,json.dumps(a).encode())
    if ref[3] != clean | extra:
        raise AssertionError(("pending extraction effects",i,c,ref,actual))


def check_module_install(npm,binary,isolated_env):
    data = [(c,False) for c in cases()]+list(lock_cases())+[(c,False) for c in workspaces()]
    def check(item):
        i,(c,race) = item
        ref,actual=pair(npm,binary,isolated_env,c,"transform-"+str(i))
        if race:
            rejected(i,c,ref,actual)
        elif ref != actual:
            raise AssertionError(("installation with extension",i,c,ref,actual))
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check,enumerate(data)))
    races=sum(int(x[1]) for x in data)
    print(f"Module install: {len(data)-races} CLI cases match, {races} partial extractions checked separately.")
    check_registry_cases("module_install",list(registry_cases()),npm,binary,isolated_env)
