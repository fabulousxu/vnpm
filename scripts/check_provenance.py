"""Compare the bytes requested for signing and the pre-verification subject checks. No keys or network."""

import base64
import hashlib
import json
from itertools import product

from check_data import check_values
from provenance_data import check_provenance_data


ORACLE = r"""
const fs = require("node:fs/promises")
let current
const check = Symbol("subject-bound")
const key = require.resolve("sigstore")
require(key)
// Capture the request before signing. Stop at verification, without
// inventing an acceptance from the signature verifier.
require.cache[key].exports = {
  attest:async (payload,type) => [type,payload.toString()],
  verify:async () => { throw check },
}
const load = fs.readFile
fs.readFile = (path,...rest) => path === "bundle" ? JSON.stringify(current) : load(path,...rest)
const vendor = require.resolve("ci-info")
const main = require.resolve("./workspaces/libnpmpublish/lib/provenance")
async function run () {
  const results = []
  for (const raw of inputs) {
    const {env={},subject,bundle} = JSON.parse(raw)
    process.env = Object.assign(Object.create(null),env)
    delete require.cache[vendor]
    delete require.cache[main]
    const ci = require("ci-info")
    const {generateProvenance,verifyProvenance} = require(main)
    if (bundle !== undefined) {
      current = bundle
      try {
        await verifyProvenance(subject,"bundle")
        throw new Error("unexpected verifier bypass")
      } catch (err) {
        if (err === check) {
          const data = JSON.stringify(bundle)
          results.push(["subject", JSON.stringify({
            content_type:bundle.mediaType, data, length:data.length
          })])
        } else {
          results.push(["error",err.message])
        }
      }
    } else if (ci.GITHUB_ACTIONS || ci.GITLAB) {
      results.push([ci.name,...await generateProvenance([subject],{})])
    } else {
      results.push([String(ci.name),"application/vnd.in-toto+json",""])
    }
  }
  console.log(JSON.stringify(results))
}
run().catch(e=>{console.error(e);process.exitCode=1})
"""


def cases(npm):
    fixtures = npm/"workspaces/libnpmpublish/test/fixtures"
    tar = (fixtures/"npmcli-libnpmpublish-test-1.0.0.tgz").read_bytes()
    subject = {"name":"pkg:npm/%40npmcli/libnpmpublish-test@1.0.0","digest":{"sha512":hashlib.sha512(tar).hexdigest()}}
    github = {"GITHUB_ACTIONS":"1","GITHUB_REPOSITORY":"s/p","GITHUB_RUN_ATTEMPT":"2","GITHUB_RUN_ID":"10",
              "GITHUB_REPOSITORY_ID":"21","GITHUB_REPOSITORY_OWNER_ID":"82","GITHUB_SHA":"abc",
              "GITHUB_SERVER_URL":"https://github.com","GITHUB_EVENT_NAME":"push","GITHUB_REF":"refs/heads/main",
              "GITHUB_WORKFLOW_REF":"s/p/.github/workflows/main.yml@refs/heads/main","RUNNER_ENVIRONMENT":"github-hosted"}
    gitlab = {"GITLAB_CI":"true","CI_PROJECT_URL":"https://gitlab.example.invalid/test","CI_JOB_ID":"t",
              "CI_PIPELINE_ID":"z","CI_CONFIG_PATH":"pipeline.yml","CI_JOB_URL":"example","CI_COMMIT_SHA":"abc"}
    text = (npm/"workspaces/libnpmpublish/lib/provenance.js").read_text()
    import re
    all_keys=list(dict.fromkeys(re.findall(r"\benv\.([A-Z][A-Z_0-9]+)",text)))
    full = {k:"fixture-"+k for k in all_keys if k.startswith(("CI","GITLAB","RUNNER"))}
    sensitive = dict.fromkeys(["NPM_ID_TOKEN","ACTIONS_ID_TOKEN_REQUEST_TOKEN","SIGSTORE_ID_TOKEN","CI_JOB_TOKEN"],
                              "never-embedded")
    for env in [github,gitlab,github|gitlab,{},full,{"CIRCLECI":"true"},{"JENKINS_URL":"x","BUILD_ID":"z"}]:
        for other in ({},{"CI":"false"},{"CI":"1"},{"CI":"true","GITHUB_ACTIONS":"yes"}):
            yield {"subject":subject,"env":env|sensitive|other}
    for key in full:
        yield {"subject":subject,"env":{k:v for k,v in full.items() if k!=key}}
        yield {"subject":subject,"env":gitlab|{key:"🛠"}}
    for key in github:
        yield {"subject":subject,"env":{k:v for k,v in github.items() if k!=key}}
    for raw in ("","absent","s/p/a@b@c","a@b","s/p/path@","@ref","s/p/🛠.yml@tag","prefix/s/p/a@b"):
        yield {"subject":subject,"env":github|{"GITHUB_WORKFLOW_REF":raw}}
    for path in sorted(fixtures.glob("*.json")):
        if path.name=="bad-bundle.json":
            continue  # malformed outer JSON is exercised at the CLI file boundary
        yield {"subject":subject,"bundle":json.loads(path.read_text())}
    for value in (b"",b"not-json",b"{}",b"[]",b'{"x":'):
        yield {"subject":subject,"bundle":{"dsseEnvelope":{"payload":base64.b64encode(value).decode()}}}
    for name,digest in product([subject["name"],"pkg:npm/x@2","",None],[subject["digest"],{},None,{"sha512":"abc"}]):
        item = {"name":name,"digest":digest}
        for subs in ([item],[item,subject],[],[{"name":name}]):
            payload = base64.b64encode(json.dumps({"subject":subs}).encode()).decode()
            yield {"subject":subject,"bundle":{"mediaType":"test/🛠","dsseEnvelope":{"payload":payload}}}


def check_provenance(npm,env,binary):
    check_provenance_data(npm)
    entries=[json.dumps(v,ensure_ascii=False) for v in cases(npm)]
    check_values(npm,env,binary,"provenance",entries,ORACLE,deny_tcp=True)
