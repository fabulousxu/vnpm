"""Local TUF fixtures. Redirect only the HTTP transport of the official TUF client."""

from dataclasses import replace
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
from urllib.parse import unquote

from mock_registry import Reply
from reference import isolated_env
from test_ports import guard


MIRROR = "/tuf-fixture/"
CACHE = "cache/_tuf/tuf-repo-cdn.sigstore.dev/"
SIGN = r"""
const crypto = require('node:crypto')
const {canonicalize} = require('@tufjs/canonical-json')
const content = JSON.parse(require('node:fs').readFileSync(0,'utf8'))
const expires = '2099-01-01T00:00:00Z'
const {privateKey, publicKey} = crypto.generateKeyPairSync('ed25519')
const publicBytes = publicKey.export({type:'spki',format:'der'}).subarray(-32)
const key = {keytype:'ed25519',scheme:'ed25519',keyval:{public:publicBytes.toString('hex')}}
const digest = text => crypto.createHash('sha256').update(text).digest('hex')
const keyid = digest(canonicalize(key))
const sign = (type, fields) => {
  const signed = {_type:type, spec_version:'1.0', version:1, expires, ...fields}
  const sig = crypto.sign(null,Buffer.from(canonicalize(signed)),privateKey).toString('hex')
  return JSON.stringify({signed, signatures:[{keyid,sig}]})
}
const file = text => ({length:Buffer.byteLength(text), hashes:{sha256:digest(text)}})
const link = text => ({...file(text),version:1})
const role = {keyids:[keyid],threshold:1}
const repo = {}
repo['root.json'] = sign('root',{
  keys:{[keyid]:key},consistent_snapshot:false,
  roles:{root:role,timestamp:role,snapshot:role,targets:role}
})
const targets = {}
for (const [name,text] of Object.entries(content)) {
  targets[name] = file(text)
  repo['targets/'+name] = text
}
repo['targets.json'] = sign('targets',{targets})
repo['snapshot.json'] = sign('snapshot',{meta:{'targets.json':link(repo['targets.json'])}})
repo['timestamp.json'] = sign('timestamp',{meta:{'snapshot.json':link(repo['snapshot.json'])}})
process.stdout.write(JSON.stringify(repo))
"""


def signed(npm,targets):
    data={name:(body if isinstance(body,str) else json.dumps(body,separators=(",",":"))) for name,body in targets.items()}
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        result=subprocess.check_output(guard([],["node","--no-global-search-paths","-e",SIGN]),
            input=json.dumps(data).encode(),cwd=npm,env=isolated_env(Path(td)),timeout=10)
    return json.loads(result)


def seed(npm,name):
    import base64
    repo=json.loads((npm/"node_modules/@sigstore/tuf/seeds.json").read_text())
    return base64.b64decode(repo["https://tuf-repo-cdn.sigstore.dev"]["targets"][name]).decode()


def transport(url):
    # No trust decisions, signing material, bundle parsing or key lookup are
    # mocked. Both clients must verify the same signed local repository.
    return """
const request=globalThis.fetch
globalThis.fetch=(url,options)=>{
  const path=new URL(url)
  if (path.origin!=='https://tuf-repo-cdn.sigstore.dev') throw new Error('unexpected fetch')
  return request(%s+path.pathname.slice(1)+path.search,options)
}
""" % json.dumps(url+MIRROR[1:])


def attach(case,url,repository):
    node=shlex.quote(shutil.which("node"))
    files={**case.files,
           "shim/node":'#!/bin/sh\nexec '+node+' --require "${0%/*}/transport.cjs" "$@"\n',
           "shim/transport.cjs":transport(url),
           CACHE+"root.json":repository["root.json"].encode()}
    return replace(case,files=files,executable=(*case.executable,"shim/node"),
                   env={**case.env,"PATH":"{BASE}/shim:"+os.environ["PATH"]})


def serve(repository,method,path,headers,body):
    if method!="GET" or body or not path.startswith(MIRROR):
        raise AssertionError((method,path,body))
    if "authorization" in headers or "npm-otp" in headers:
        raise AssertionError("unexpected registry credential sent to TUF")
    name=unquote(path[len(MIRROR):])
    if name=="2.root.json":
        return Reply({},404)
    if name not in repository:
        raise AssertionError(("unexpected TUF target",name))
    return Reply(repository[name].encode())
