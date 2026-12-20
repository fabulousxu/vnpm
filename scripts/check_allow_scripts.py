"""Exercise script-allowed.js and resolve-allow-scripts.js on isolated inputs.

Related upstream suites are workspaces/arborist/test/script-allowed.js and
test/lib/utils/resolve-allow-scripts.js. No package code is executed.
"""
import itertools
import json

from check_data import check_values


def identities():
    path = "/app/node_modules/alias"
    root = {"path":path, "realpath":path}
    p = {"name":"p","spec":"^1"}
    alias = {"name":"alias","spec":"npm:p@^1"}
    q = {"name":"q","spec":"*"}
    keys = ["p","p@*","@s/p","alias","fake","p@1.2.3","p@1.2.4","p@1.2.3 || 2.0.0",
            "p@2.0.0 || v1.2.3","p@1.2.3 ||","p@v1.2.3","p@1.2.3+x","p@^1","p@latest",
            "p@1.2.3-beta.1","p@1.2.3-beta.1 || 2.0.0","alias@npm:p","q","p@^1 || 2.0.0",
            "file:node_modules/alias","file:./local","file:p.tgz","invalid name@"]
    policies = [None,{},{"fake":True},{"alias":True},{"p":"true"},{"p":True},{"p":False},
                {"p":True,"p@1.2.3":False},{"p@1.2.3":False,"p":True},{"p@2.0.0":False,"p":True},
                {"p@^1":True,"q":False},{"p@1.2.3 || 2.0.0":True},{"@s/p":True},
                {"p@latest":False,"p":True},{"file:node_modules/alias":True}]
    for edges,url in itertools.product(
        [[],[p],[alias],[q],[{"name":"bad name","spec":"1"},alias],[q,p]],
        ["","https://r/p/-/p-1.2.3.tgz","https://r/path/@s%2fp/-/p-1.2.3.tgz",
         "https://r/@s/p/-/p-1.2.3.tgz","https://r/x/-/p/-/p-1.2.3-beta.1.tgz",
         "https://r/p/-/p-1.2.3+x.tgz","https://r/p/-/p-bad.tgz","https://r/nonstandard",
         "https://r/p/-/q-1.2.3.tgz","https://r/p/-/p-1.2.3.tgz?token=dummy"]):
        for bundled in [False,True]:
            yield dict(root,registry=bool(edges),edges=edges,resolved=url,bundled=bundled,
                       keys=keys,policies=policies)
    link = {"registry":True,"edges":[alias],"resolved":"file:../local"}
    for actual,store,links in itertools.product(
        [path,"/app/local","/real/node_modules/.store/abc/node_modules/p",
         "/app/node_modules/.store/p","/app/node_modules/.storehouse/p"], [True,False],
        [[],[link],[dict(link,registry=False)],[link,dict(link,edges=[q])],[link,dict(link,edges=[])],
         [link,dict(link,edges=[p])],[link,link]]):
        ident = dict(root,inStore=store,realpath=actual,links=links,keys=keys+[actual,"file:../local"],policies=policies)
        yield ident
        yield dict(ident,resolved="file:/app/other")
        yield dict(ident,edges=[q])
    git = ["github:foo/bar","foo/bar#deadbee","git+https://github.com/foo/bar.git",
           "git+ssh://git@github.com/foo/bar.git#deadbeef","git+https://user@github.com/foo/bar.git#deadbeef",
           "git+https://github.com/foo/bar.git#deadbeefcafebabe","git+https://git.example/a.git#deadbeef",
           "git+https://github.com/foo/bar.git#main", "git+ssh://git@github.com/foo/baz.git#deadbeef"]
    addresses = ["file:../local","file:local","file:/app/local","/app/local","file:p.tgz","file:/app/p.tgz",
                 "https://example.test/a.tgz","https://example.test/a.tgz#access_token=test",
                 "https://example.test/a.tgz?token=dummy","https://user:pwd@example.test/a.tgz",
                 "https://username@example.test/a.tgz","https:////user:pwd@example.test/a.tgz",
                 "https:////username@example.test/a.tgz","https://r/p/-/p-1.2.3.tgz","invalid name@@@"]
    for url in git+addresses:
        specs = (git if url in git else addresses) + ["p","file:./local","./p.tgz","foo/bar#deadbeef012"]
        yield dict(root,resolved=url,keys=specs,policies=[{key:True} for key in specs]+[{url:False,"p":True}])


IDENTITY_JS = """
const a = require('@npmcli/arborist/lib/script-allowed.js')
const inbound = j => ({
  resolved:j.resolved || null, edgesIn:new Set(j.edges || []), isRegistryDependency:!!j.registry,
})
console.log(JSON.stringify(inputs.map(text => {
  const j=JSON.parse(text)
  const n={...inbound(j), root:{path:'/app', realpath:'/real'}, name:'fake', version:'9.9.9',
      path:j.path, realpath:j.realpath, inBundle:!!j.bundled, isInStore:!!j.inStore,
      linksIn:new Set((j.links || []).map(inbound))}
  const t=a.getTrustedRegistryIdentity(n), d=a.trustedDisplay(n)
  return [t&&[t.name,t.version],[d.name,d.version],a.resolvedSourceSpecs(n),a.getPolicySourceKey(n),
      j.keys.map(k => [a.matches(n,k,false),a.matches(n,k,true)]),j.policies.map(p => a(n,p))]
})))
"""


def policies():
    for global_mode,skip,pkg,rc,cli in itertools.product(
            [False,True], [False,True],
            [None,"p",{},{"p":True,"q":False},{"p@next":False,"q@^1":True},{"p":1,"q":None},
             {"p@1.2.3 || 1.2.4":True,"a@npm:b":True,"invalid name@":False},[True,False]],
            [{},{"user":["x"]},{"project":[" , "],"user":["p, p , q","r"]},
             {"project":["p@^1"],"user":["x"]},{"builtin":["default"],"global":["global"]}],
            [{},{"cli":["p, q"],"env":["r"]},{"env":["a@next","pkg@1.2.3"]}]):
        yield dict(isGlobal=global_mode,skip=skip,allowScripts=pkg,**rc,**cli)


RESOLUTION_JS = """
const resolve = require('./lib/utils/resolve-allow-scripts.js')
const fs=require('node:fs'),path=require('node:path'),os=require('node:os')
const prefix=fs.mkdtempSync(path.join(os.tmpdir(),'policy-'))
const out=[]
let warnings=[]
process.on('log',(level,key,msg) => {
  if (level==='warn' && key==='install-scripts') warnings.push(msg)
})
;(async()=>{
  try {
    for(const text of inputs) {
      const j=JSON.parse(text)
      fs.writeFileSync(path.join(prefix,'package.json'),JSON.stringify({allowScripts:j.allowScripts}))
      const npm={prefix,global:j.isGlobal,config:{get:(key,src)=>j[src]}}
      warnings=[]
      try {
        const {policy,source}=await resolve(npm,{skipProjectConfig:j.skip})
        out.push([JSON.stringify(policy),source,warnings])
      } catch(e) {
        if(e.code!=='EALLOWSCRIPTS') throw e
        out.push(e.message)
      }
    }
    console.log(JSON.stringify(out))
  } finally { fs.rmSync(prefix,{recursive:true}) }
})()
"""


def check_allow_scripts(npm,env,binary):
    for mode,cases,js in [("scriptIdentity",identities,IDENTITY_JS),("allowScripts",policies,RESOLUTION_JS)]:
        check_values(npm,env,binary,mode,[json.dumps(x) for x in cases()],js)


def enumeration():
    for registry,gyp,opt,events,version,disk in itertools.product(
            [False,True],[False,True],[None,False,True],
            [[],["preinstall"],["install"],["prepare"],["postinstall","prepare"],
             ["prepare","postinstall","preinstall","install"]], [None,"1.0.0"],
            [None,"{",{},{"version":"1.0.0","scripts":{"install":"from disk"}},
             {"version":"2.0.0","scripts":{"prepare":"other"}}]):
        pkg={"scripts":{e:e for e in events},"hasInstallScript":True}
        if opt is not None:
            pkg["gypfile"]=opt
        if version:
            pkg["version"]=version
        yield dict(pkg=pkg,registry=registry,gyp=gyp,disk=disk)
        yield dict(pkg=dict(pkg,hasInstallScript=False),registry=registry,gyp=gyp,disk=disk)


ENUM_JS = """
const scripts = require('@npmcli/arborist/lib/install-scripts.js')
const fs=require('node:fs'),path=require('node:path'),os=require('node:os')
const root=fs.mkdtempSync(path.join(os.tmpdir(),'scripts-'))
const out=[]
;(async()=>{
  try {
    for(const text of inputs) {
      const {pkg,registry,gyp,disk}=JSON.parse(text)
      const manifest=path.join(root,'package.json'),binding=path.join(root,'binding.gyp')
      if(disk===null) fs.rmSync(manifest,{force:true})
      else fs.writeFileSync(manifest,typeof disk==='string'?disk:JSON.stringify(disk))
      if(gyp) fs.writeFileSync(binding,'{}')
      else fs.rmSync(binding,{force:true})
      const hasInstallScript=!!(pkg.hasInstallScript || pkg.scripts.preinstall ||
                                  pkg.scripts.install || pkg.scripts.postinstall)
      out.push(JSON.stringify(await scripts({package:pkg,path:root,isRegistryDependency:registry,hasInstallScript})))
    }
    console.log(JSON.stringify(out))
  } finally { fs.rmSync(root,{recursive:true}) }
})()
"""


def check_install_events(npm,env,binary):
    check_values(npm,env,binary,"installEvents",[json.dumps(x) for x in enumeration()],ENUM_JS)
