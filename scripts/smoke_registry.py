"""A private registry endpoint for the unmodified smoke CLI, including its stripped environment."""

from contextlib import contextmanager
import base64
import hashlib
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import tempfile

import private_https
from mock_registry import Registry, Reply
from reference import BIN
from upstream_registry import fixture_response, require_loopback


ABBREV_ARCHIVE = "/abbrev/-/abbrev-1.0.4.tgz"


def isolate():
    private_https.isolate(["registry.npmjs.org"], "VNPM_SMOKE_FD")


def inventory(reference, content):
    path = reference/"smoke-tests/test/fixtures/large-install/package-lock.json"
    packages = json.loads(path.read_bytes())["packages"]
    wanted = {v["resolved"]: v["integrity"] for k,v in packages.items() if k}
    found = {"sha512-"+base64.b64encode(hashlib.sha512(p.read_bytes()).digest()).decode("ascii")
             for p in content.rglob("*.tgz") if p.is_file() and not p.is_symlink()}
    matches = sum(sri in found for sri in wanted.values())
    print(f"Large install: {len(packages)-1} slots, {len(wanted)} distinct URLs, "
          f"{matches} with matching archive bytes in Arborist fixtures.",flush=True)


def fixture_dispatch(content, snapshot=None):
    """Use the same request policy for the offline inventory and the TLS server."""
    archive = ABBREV_ARCHIVE
    metadata = json.loads((content/"abbrev.min.json").read_bytes())
    dist = metadata["versions"]["1.0.4"]["dist"]
    tar = (content/archive[1:]).read_bytes()
    if (dist["tarball"] != "https://registry.npmjs.org"+archive or
            dist["shasum"] != hashlib.sha1(tar).hexdigest()):
        raise AssertionError("invalid abbrev smoke fixture")

    def dispatch(_, method, path, headers, body):
        if (method != "GET" or body or headers.get("host") != "registry.npmjs.org" or
                "authorization" in headers or "npm-otp" in headers):
            raise AssertionError(("unexpected smoke request",method,path))
        if path == "/abbrev":
            return fixture_response(content,method,path,headers,body)
        if path == archive:
            return Reply(tar,200,{"content-type":"application/octet-stream"})
        if snapshot is not None:
            return snapshot.reply(path)
        return Reply({"error":"package unavailable in offline smoke fixture"},404)

    return dispatch


@contextmanager
def endpoint(reference, env, snapshot=None):
    require_loopback()
    listener = socket.socket(fileno=int(os.environ.pop("VNPM_SMOKE_FD")))
    listener.set_inheritable(False)
    if listener.getsockname() != ("127.0.0.1",443):
        raise RuntimeError("unexpected smoke listener")
    content = reference / "workspaces/arborist/test/fixtures/registry-mocks/content"
    inventory(reference, content)
    archive = ABBREV_ARCHIVE
    dispatch = fixture_dispatch(content, snapshot)

    with tempfile.TemporaryDirectory(dir=reference.parent) as tmp:
        key = Path(tmp)/"server.key"
        cert = Path(tmp)/"server.pem"
        subprocess.run(["/usr/bin/openssl","req","-x509","-newkey","rsa:2048","-sha256","-nodes",
                        "-days","1","-subj","/CN=registry.npmjs.org",
                        "-addext","subjectAltName=DNS:registry.npmjs.org","-keyout",key,"-out",cert],
                       cwd=tmp,env=env,check=True,capture_output=True,timeout=30)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert,key)
        # The smoke harness builds fresh environments. Add the test CA only.
        # A builtin npmrc would be copied to every global npm by reify-finish.
        bootstrap = Path(tmp)/"child-ca.cjs"
        bootstrap.write_text("""
const child = require('node:child_process').ChildProcess.prototype
const spawn = child.spawn
const ca = %s
child.spawn = function (opts) {
  if (Array.isArray(opts.envPairs) && !opts.envPairs.some(x => /^npm_config_cafile=/i.test(x))) {
    opts = { ...opts, envPairs: [...opts.envPairs, ca] }
  }
  return spawn.call(this, opts)
}
""" % json.dumps(f"npm_config_cafile={cert}"))
        with Registry(dispatch, tls=tls, listener=listener) as registry:
            try:
                yield {**env, "NODE_OPTIONS": f'--require="{bootstrap}"'}
            finally:
                paths = [r[1] for r in registry.requests]
                print(f"Isolated smoke registry: {len(paths)} GETs, {paths.count('/abbrev')} abbrev metadata, "
                      f"{paths.count(archive)} verified archives.",flush=True)
                if snapshot is not None:
                    record = snapshot.summary() | {"requests": paths}
                    reports = BIN.parent / "smoke-registry"
                    reports.mkdir(parents=True, exist_ok=True)
                    with tempfile.NamedTemporaryFile(mode="w", dir=reports, suffix=".json", delete=False) as out:
                        json.dump(record, out, indent=2)
                        print(f"Smoke request log: {out.name}", flush=True)
                if paths.count("/abbrev") != 1 or paths.count(archive) != 1:
                    raise AssertionError("proxy smoke test did not make the expected two HTTPS requests")
                if snapshot is not None and snapshot.missing:
                    raise AssertionError(("unavailable snapshot routes", sorted(snapshot.missing)))
