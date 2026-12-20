"""Arborist npm-extension.js transform failures, replacements and provenance."""

from itertools import product
import json
from check_data import check_values


def cases():
    deps = {"z":"1","a":"^2","b":"file:b","foo":"x","a/b":"3"}
    meta = {"a":{"optional":True,"deep":{"a":0,"b":[True,False]}}}
    names = {"1":"1","2":"2","10":"3","a":"4","😸":"5","\ue000":"6","b":"7","__proto__":"8"}
    manifests = [{}, {"name":""}, {"name":"p"}, {"name":"p","version":"1.0.0"},
                 {"name":"@s/p","version":"0.1.0","dependencies":deps, "optionalDependencies":{"z":"2"},
                  "peerDependencies":{"a":"1"},"peerDependenciesMeta":meta,"scripts":{"install":"no"}},
                 {"name":"p","version":"bad","dependencies":names,"author":{"name":"A","email":"E"}}]
    fields = ["dependencies","optionalDependencies","peerDependencies","peerDependenciesMeta"]
    for pkg in manifests:
        yield dict(pkg=pkg, mode="promise")
        yield dict(pkg=pkg, mode="throw", message="oops\nsecond")
        for out in [pkg, {}, None, False, 2, "2", [], [[]], {"name":"p"},
                    {"name":pkg.get("name")}, {"author":{"email":"E","name":"A"}},
                    {"scripts":{"install":"no"}}, {"peerDependenciesMeta":meta},
                    {"peerDependenciesMeta":{"a":{"deep":{"b":[True,False],"a":0},"optional":True}}},
                    {"dependencies":{},"optionalDependencies":names,"peerDependencies":{"p":"1"}},
                    {"dependencies":deps,"optionalDependencies":None,"name":"hijacked","main":"evil"}]:
            yield dict(pkg=pkg,out=out)
        for field,val in product(fields,[None, False, 1, 0, 3.5, True, [], {}, [1], [False], "", "2",
                                         {"e":None}, {"k":[]}, {"x":True}, {"d":{}}, {"d":{"x":1}},
                                         {"c":"1","d":"-"}, deps, names, meta, {"a":{"optional":False}}]):
            yield dict(pkg=pkg,out={field:val})
            yield dict(pkg=pkg,out={**pkg,field:val})
        for k in ["name","version","bin","main","scripts","funding","_resolved","_integrity",
                  "devDependencies","constructor","__proto__","extra"]:
            yield dict(pkg=pkg,out={k:"changed","dependencies":None})
            yield dict(pkg=pkg,out={"dependencies":deps,k:"changed"})


ORACLE = r"""
const Extension = require('./workspaces/arborist/lib/npm-extension.js')
const fs = require('node:fs')
const path = require('node:path')
const root = fs.mkdtempSync(path.join(process.cwd(), '..', 'transform-'))
const file = path.join(root, '.npm-extension.cjs')
async function main () {
  fs.writeFileSync(file, 'exports.transformManifest = (pkg, ctx) => global.invoke(pkg, ctx)')
  const ext = new Extension({root})
  await ext.load()
  const check = line => {
    const {pkg,out,mode,message} = JSON.parse(line)
    const before = JSON.stringify(pkg)
    global.invoke = (clone,ctx) => {
      clone.name = 'changed on clone'
      if (mode === 'throw') throw new Error(message)
      if (mode === 'promise') return Promise.resolve(out)
      return out
    }
    try {
      const result = ext.apply(pkg,{memoize:false})
      return result && [JSON.stringify(result.pkg),JSON.stringify(result.applied)]
    } catch(e) {
      if (!e.code) throw e
      return [e.code,e.message]
    } finally {
      if (before !== JSON.stringify(pkg)) throw new Error('changed original manifest')
    }
  }
  console.log(JSON.stringify(inputs.map(check)))
}
main().finally(()=>fs.rmSync(root,{recursive:true}))
"""


def check_transform(npm, env, binary):
    check_values(npm,env,binary,"transform",list(map(json.dumps,cases())),ORACLE)
