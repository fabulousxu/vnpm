"""libnpmpublish wire data. Only the HTTP transport is replaced in the JS oracle."""

import base64
import json
from itertools import product
import subprocess

from check_data import check_values


ORACLE = r"""
const key = require.resolve('npm-registry-fetch')
const original = require(key)
let sent
const capture = Object.assign(async (path, opts) => {
  sent = [opts.method, String(path), JSON.stringify(opts.body)]
  return {json: async () => ({stageId:'stage'})}
}, original)
require.cache[key].exports = capture
const {publish} = require("libnpmpublish")
async function run () {
  const outputs = []
  for (const raw of inputs) {
    const {pkg, data, nodeVersion, ...opts} = JSON.parse(raw)
    sent = null
    try {
      await publish(pkg, Buffer.from(data,'base64'), opts)
      if (!sent) throw new Error("publish completed without a request")
      outputs.push(sent)
    } catch (e) {
      if (sent) throw e
      outputs.push(["error", e.code || "", e.message])
    }
  }
  console.log(JSON.stringify(outputs))
}
run().catch(e => {console.error(e);process.exitCode=1})
"""


def cases(node):
    # workspaces/libnpmpublish/test/publish.js. Scoped and unscoped, stage,
    # access, private, extensions, patch metadata and invalid versions.
    pkg = {"name":"p","version":"1.2.3"}
    def row(data=b"a",**values):
        return json.dumps(dict({"pkg":pkg,"nodeVersion":node,"registry":"https://example.invalid/api/",
                                "data":base64.b64encode(data).decode()},**values),ensure_ascii=False)

    for name,access,stage,release in product(["p","@s/p","oldPkg"],[None,"public","restricted"],
                                             [False,True],[None,"12.2.3"]):
        yield row(pkg={**pkg,"name":name},access=access,stage=stage,npmVersion=release)
    for registry,version,tag in product(["https://EXAMPLE.invalid","http://127.0.0.1:8888/path/",
                                         "https://example.invalid/api/path","https://example.invalid:443/a/b/"],
                                        ["1.0.0","v2.0.1+test","1.2.3-beta.2","= 1.2.3","1.0.0+exp.sha.5114f85"],
                                        ["next","release"]):
        yield row(pkg={"name":"@s/p","version":version,"description":"👁\nHello"},
                  registry=registry,defaultTag=tag)
    for extra in [{"private":True},{"private":{}},{"private":False},{"private":"false"},
                  {"packageExtensions":{}},{"packageExtensions":None},{"packageExtensions":False},
                  {"packageExtensions":True,"private":True},{"patchedDependencies":{"a@1":"a.patch"}},
                  {"patchedDependencies":False},{"patchedDependencies":None},{"tag":"beta"},{"tag":False},
                  {"tag":"__proto__"},{"tag":1},{"tag":["test"]},{"description":None},{"description":""},
                  {"_id":"old","_nodeVersion":"v0","_npmVersion":"1","_resolved":"file:abc"},
                  {"version":"bad"},{"version":""},{"version":"01.2.3"},{"version":None},{"version":42},
                  {"version":"not a version"},{"name":"bad name"},{"name":"_invalid"},{"name":".x"},
                  {"name":"@no-scope"},{"name":"node_modules"},{"name":"favicon.ico"},{"name":"@s/old_Pkg"},
                  {"dist":None},{"dist":[]},{"dist":["foo"]},{"dist":"str"},
                  {"dist":{"other":True,"tarball":"previous","integrity":"test","shasum":"old"}},
                  {"dist":{"signatures":[{"keyid":"key1"}]},"scripts":{"run":"go"},"access":"public"}]:
        for stage,release in product([False,True],[None,"12.2.3"]):
            yield row(pkg={**pkg,**extra},stage=stage,npmVersion=release)
    for n in [0,1,2,3,4,5,7,8,15,16,31,32,63,64,65,127,128,255,256,257,511,1025,4096,65537]:
        for stage in [False,True]:
            yield row(bytes(i%256 for i in range(n)),stage=stage)


def inputs(npm,env):
    node = subprocess.check_output(["node","--print","process.versions.node"],cwd=npm,env=env,text=True).strip()
    return list(cases(node))


def check_publish(npm,env,binary):
    check_values(npm,env,binary,"publish",inputs(npm,env),ORACLE,deny_tcp=True)
