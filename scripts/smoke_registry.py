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
import sys
import tempfile

from mock_registry import Registry, Reply
from upstream_registry import fixture_response, require_loopback


# Bind mounts never propagate out of this new user/mount/network namespace.
# Only the listening socket survives dropping the namespace capabilities.
ENTER = """
import os, socket, subprocess, sys
from pathlib import Path
import tempfile
if [name for _, name in socket.if_nameindex()] != ['lo']:
    raise RuntimeError('expected isolated network')
subprocess.run(['/usr/sbin/ip','link','set','lo','up'], check=True)
with tempfile.TemporaryDirectory() as td:
    for name, text in [('hosts', '127.0.0.1 localhost registry.npmjs.org\\n::1 localhost\\n'),
                       ('nsswitch.conf', 'passwd: files\\ngroup: files\\nhosts: files\\nservices: files\\n')]:
        src = Path(td)/name
        src.write_text(text)
        src.chmod(0o444)
        subprocess.run(['/usr/bin/mount','-n','-i','--bind',src,Path('/etc',name).resolve()],check=True)
sock = socket.socket()
sock.bind(('127.0.0.1',443))
sock.set_inheritable(True)
os.environ['VNPM_SMOKE_FD'] = str(sock.fileno())
os.execv('/usr/bin/setpriv', ['setpriv','--inh-caps=-all','--ambient-caps=-all',
    '--bounding-set=-all','--',sys.executable,*sys.argv[1:]])
"""


def isolate():
    if "VNPM_SMOKE_FD" not in os.environ:
        os.execv("/usr/bin/unshare", ["unshare", "--mount", "--propagation", "private", "--user",
                 "--map-current-user", "--keep-caps", "--net", "--", sys.executable, "-I", "-c", ENTER,
                 str(Path(sys.argv[0]).resolve()), *sys.argv[1:]])
    require_loopback()
    if {x[4][0] for x in socket.getaddrinfo("registry.npmjs.org", 443)} != {"127.0.0.1"}:
        raise RuntimeError("unexpected smoke DNS result")
    caps = {"CapEff", "CapPrm", "CapAmb", "CapBnd"}
    found = [int(line.split()[1],16) for line in Path("/proc/self/status").read_text().splitlines()
             if line.split(":")[0] in caps]
    if found != [0]*len(caps):
        raise RuntimeError("fixture children must not retain capabilities")

def inventory(reference, content):
    path = reference/"smoke-tests/test/fixtures/large-install/package-lock.json"
    packages = json.loads(path.read_bytes())["packages"]
    wanted = {v["resolved"]: v["integrity"] for k,v in packages.items() if k}
    found = {"sha512-"+base64.b64encode(hashlib.sha512(p.read_bytes()).digest()).decode("ascii")
             for p in content.rglob("*.tgz") if p.is_file() and not p.is_symlink()}
    matches = sum(sri in found for sri in wanted.values())
    print(f"Large install: {len(packages)-1} slots, {len(wanted)} distinct URLs, "
          f"{matches} with matching archive bytes in Arborist fixtures.",flush=True)


@contextmanager
def endpoint(reference, env):
    require_loopback()
    listener = socket.socket(fileno=int(os.environ.pop("VNPM_SMOKE_FD")))
    listener.set_inheritable(False)
    if listener.getsockname() != ("127.0.0.1",443):
        raise RuntimeError("unexpected smoke listener")
    content = reference / "workspaces/arborist/test/fixtures/registry-mocks/content"
    inventory(reference, content)
    archive = "/abbrev/-/abbrev-1.0.4.tgz"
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
        return Reply({"error":"package unavailable in offline smoke fixture"},404)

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
                if paths.count("/abbrev") != 1 or paths.count(archive) != 1:
                    raise AssertionError("proxy smoke test did not make the expected two HTTPS requests")
