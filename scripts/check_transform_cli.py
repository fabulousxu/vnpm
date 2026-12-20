"""Arborist load-actual and ls/explain with local, purpose-written extensions."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_ls import files
from offline_pair import pair

root = {"name":"project","version":"1.0.0","dependencies":{"a":"1"}}
a = {"name":"a","version":"1.0.0"}
b = {"name":"b","version":"2.0.0"}
esm = "project/.npm-extension.mjs"
cjs = "project/.npm-extension.cjs"


def module(body, fmt="cjs"):
    f = "function transformManifest(pkg,ctx){if(pkg.name!=='a')return pkg;" + body + "}"
    if fmt == "mjs":
        return "export " + f
    if fmt == "default":
        return f + "; export default {transformManifest}"
    if fmt == "nested":
        return f + "; module.exports={default:{transformManifest}}"
    return f + "; exports.transformManifest=transformManifest"


def project(src=None, *, rules=None, fmt="cjs", app=root, dep=a, extra=None, data=None):
    if rules is not None:
        app = dict(app,packageExtensions=rules)
    tree = files({"":app,"node_modules/a":dep,"node_modules/b":b,**(extra or {})})
    if src is not None:
        tree[esm if fmt in ("default","mjs") else cjs] = module(src,fmt)
    return tree | (data or {})


def scenario(cmd, data, **kw):
    return Case(cmd,files=data,env={"UV_THREADPOOL_SIZE":"1"},**kw)


commands = ["ls -a", "ls -a --json", "ls -a --color=always", "ll -a --json",
            "explain b", "explain b --color=always", "explain b --json",
            "query '*'", "query '.prod'","fund --json"]
add = "return {dependencies:{b:'^2'}}"


def ordinary():
    for fmt,cmd in product(["cjs","mjs","default","nested"],commands):
        yield scenario(cmd, project(add,fmt=fmt))
    for body,cmd in product([
        "pkg.dependencies = {b:'*'}; return pkg",
        "pkg.name='private-clone'; return {}",
        "return {optionalDependencies:{b:'2'}}",
        "return {peerDependencies:{b:'2'},peerDependenciesMeta:{b:{optional:true}}}",
        "return {dependencies:{missing:'1'}}",
        "return {optionalDependencies:{missing:'2'}}",
        "return {dependencies:{b:'1'}}",
        "return {dependencies:{}}",
        "return {dependencies:{b:'2'}}",
        "return {dependencies:{b:'2'}, peerDependencies:{b:'2'}}",
        "ctx.log('message'); console.log(ctx.root,ctx.extensionPoint,Object.keys(pkg)); return pkg",
        "process.stdout.write('prefix');console.error('note');return pkg",
    ],commands):
        yield scenario(cmd,project(body,dep=dict(a,dependencies={"b":"*"})))
    for rules,cmd in product([{"a":{"dependencies":{"b":"2"}}},{"a@1":{"peerDependencies":{"b":"2"}}},
                              {"a":{"optionalDependencies":{"b":"2"}}},{"a":{"peerDependencies":{"b":"*"},
                               "peerDependenciesMeta":{"b":{"optional":True}}}},{"a":{}},{"a@3":{}},
                              {"a":{"dependencies":{"x":"1"}}}],commands):
        yield scenario(cmd,project(rules=rules))
        yield scenario(cmd,project(add,rules=rules))
        yield scenario(cmd,project("return {dependencies:{}}",rules=rules,dep=dict(a,dependencies={"b":"0"})))


def failures():
    for body,cmd in product([
        "return null", "return []", "return false", "return 0", "return 'x'",
        "throw new Error('broken\\nsecond')", "return Promise.resolve(pkg)", "return {then(){}}",
        "return {name:'other'}", "return {scripts:{postinstall:'never'}}",
        "return {dependencies:[]}", "return {dependencies:0}", "return {optionalDependencies:null}",
        "return {peerDependenciesMeta:{b:0}}", "return {peerDependencies:{b:false}}",
        "return {dependencies:{b:'1'}, license:'invalid'}",
    ], ["ls","ls --silent", "ls --json", "explain b --json", "query '*'"]):
        yield scenario(cmd,project(body))
    for src,cmd in product(["module.exports={}", "throw new Error('load error')",
                            "exports.transformManifest=1","exports.transformManifest = ;",
                            "exports.default={transformManifest:'x'}"],
                           ["ls","ls --color=always","ls --json","ls --ignore-scripts"]):
        yield scenario(cmd,project(data={cjs:src}))
    for rules,cmd in product(["bad",{"a":{"scripts":{}}},{"a":{},"a@1":{}},{"a@next":{}},
                              {"a":{"peerDependenciesMeta":{"b":{}}}}],["ls","ls --json","ls --ignore-scripts"]):
        yield scenario(cmd,project(rules=rules))
        yield scenario(cmd,project("throw new Error('first')",rules=rules))


def options():
    path = "project/scripts/repair.cjs"
    source = "require('node:fs').appendFileSync('loaded','1');" + module(add)
    for flags,cmd in product(["", " --ignore-scripts", " --ignore-extension",
                     " --ignore-scripts --no-ignore-extension", " --no-ignore-extension --ignore-scripts",
                     " --extension-file=scripts/repair.cjs", " --ignore-extension --extension-file=scripts/repair.cjs",
                     " --extension-file=./.npm-extension.mjs", " --package-lock-only"],
                    ["ls -a --json", "explain b", "query '*'"]):
        yield scenario(cmd+flags,project(data={path:source,cjs:module("return pkg")}))
        yield scenario(cmd+flags,project(data={path:source,esm:module(add,"mjs"),cjs:module("return pkg")}))
    for cmd in commands:
        yield scenario(cmd, project(data={"project/scripts/repair.cjs":source}),
                       links={cjs:"scripts/repair.cjs"})
        yield scenario(cmd, project(add,data={"project/node_modules/a/.npm-extension.cjs":"throw Error('wrong root')"}))


def special():
    for cmd in commands:
        app = dict(root,workspaces=["members/*"],dependencies={**root["dependencies"],"w":"*"})
        extra = {"members/w":{"name":"w","version":"1.0.0"}, "members/w/.x":{}}
        data = {"project/members/w/.npm-extension.cjs":"throw Error('workspace must not run')"}
        src = module(add).replace("if(pkg.name!==", "if(['project','w'].includes(pkg.name))throw Error('own package');if(pkg.name!==")
        yield scenario(cmd, project(app=app,extra=extra,data={**data,cjs:src}),links={"project/node_modules/w":"../members/w"})
        source = "let count=0;exports.transformManifest=p=>{if(p.name==='a'&&++count>1)throw Error('twice');return p}"
        aliases = dict(root,dependencies={"a":"*","alias":"npm:a@*"})
        yield scenario(cmd,project(app=aliases,extra={"node_modules/alias":a},data={cjs:source}))
        # The link points to an installed dependency in a nested node_modules.
        link = {"project/node_modules/alias":"../lib/node_modules/a"}
        yield scenario(cmd,project(add,app=aliases,extra={"lib/node_modules/a":a}),links=link)


def order_cases():
    extra = {"node_modules/c":dict(a,name="c",dependencies={"b":"2"})}
    app = dict(root,dependencies={"a":"1","c":"1"})
    for cmd in ["explain b","explain b --json","query '*'","ls -a","ls -a --json"]:
        dep = dict(a,dependencies={"b":"*"})
        for rules in [{},{"a":{"peerDependencies":{"opt":"*"}}},
                      {"c":{"optionalDependencies":{"no":"*"}}}]:
            for src in [None,add,"return {optionalDependencies:{x:'*'}}"]:
                yield scenario(cmd,project(src,app=app,dep=dep,extra=extra,rules=rules))
    for cmd in ["ls --json", "ls -a"]:
        for src in [
            "process.stdout.write('测试\\n'.repeat(4096));return pkg",
            "console.log(JSON.stringify(pkg));return pkg",
            "console.log(JSON.stringify({foo:'1234',field:pkg.description?.length}));return {dependencies:{b:'*'}}",
            "if(ctx.root!==process.cwd() || ctx.extensionPoint!=='transformManifest')throw Error('bad context');return pkg",
        ]:
            yield scenario(cmd,project(src,dep=dict(a,description="🌊"*20000)))


def alias_cases():
    app = dict(root,dependencies={"@org/a":"1", "alias":"npm:@org/a@1", "a":"1"})
    tag = "let count=0;exports.transformManifest=p=>{if(p.name!=='@org/a')return p;"
    tag += "console.log('invoked', ++count,p.description);return {dependencies:{b:'2'}}}"
    same = {"name":"@org/a","version":"1.0.0"}
    for cmd in commands:
        for props in [{},{"_integrity":"sha512-test"},{"version":"1.0.1"},
                      {"_resolved":"https://example.invalid/a"}]:
            extra = {"node_modules/@org/a":dict(same,description="scoped"),
                     "node_modules/alias":dict(same,description="alias",**props)}
            yield scenario(cmd,project(app=app,extra=extra,data={cjs:tag}))


def cases():
    yield from alias_cases()
    yield from order_cases()
    yield from ordinary()
    yield from failures()
    yield from options()
    yield from special()


def check_transform_cli(npm,binary,isolated_env):
    def check(item):
        i,c=item
        expected,actual=pair(npm,binary,isolated_env,c,i)
        if expected != actual:
            raise AssertionError(("actual transform",i,c,expected,actual))
    rows = list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check,enumerate(rows)))
    print(f"Installed tree transforms: {len(rows)} CLI cases match (streams, status, files and links).")
    check_boundaries(npm,binary,isolated_env)


def check_boundaries(npm,binary,isolated_env):
    # A source owned by this test, deliberately outside the synthetic root.
    # The reference follows the symlink. vnpm must refuse before loading it.
    for fmt,opt in product(["cjs","mjs"],[False,True]):
        file = ("lib/transform." if opt else ".npm-extension.") + fmt
        flags = " --extension-file="+file if opt else ""
        src = ("import fs from 'node:fs';" if fmt=="mjs" else "const fs=require('fs');")
        src += "fs.writeFileSync('ran','yes');"+module(add,fmt)
        data = project(data={"outside."+fmt:src, "case-root":"{BASE}/project"})
        links = {"project/"+file:("../../" if opt else "../")+"outside."+fmt}
        c = scenario("ls --json"+flags,data,links=links)
        ref,actual = pair(npm,binary,isolated_env,c,"symlink")
        trace = {"extensionPoint":"transformManifest","dependencies":["b"]}
        expected = {"version":"1.0.0","name":"project","dependencies":{"a":{
            "version":"1.0.0","overridden":False,"npmExtensionApplied":trace}}}
        if ref[:3] != (0,(json.dumps(expected,indent=2)+"\n").encode(),b""):
            raise AssertionError(("reference extension changed",fmt,opt,ref))
        code = "ENPMEXTENSIONPATH"
        # Config converts an explicit file into an absolute path before discovery.
        selected = ref[3]["case-root"][2].decode()+"/"+file if opt else ""
        msg = 'extension-file "'+selected+'" must resolve inside the project root'
        out = {"error":{"code":code,"summary":msg,"detail":""}}
        err = "npm error code "+code+"\nnpm error "+msg+"\nnpm error Log files were not written due to the config logs-max=0\n"
        if actual[:3] != (1,(json.dumps(out,indent=2)+"\n").encode(),err.encode()):
            raise AssertionError(("unsafe extension rejection",fmt,opt,actual))
        if "project/ran" in actual[3] or ref[3] != actual[3] | {"project/ran":("file",0o644,b"yes")}:
            raise AssertionError(("escaped project",fmt,opt,ref,actual))
    print("Project extension safety: 4 symlink escapes rejected before execution.")
