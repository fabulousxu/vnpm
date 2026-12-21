"""Serve Arborist's own registry-mocks for fetches that precede nock setup."""

from contextlib import contextmanager
from pathlib import Path
import re
import socket
import ssl
import subprocess
import tempfile
from urllib.parse import unquote

from mock_registry import Registry, Reply


def require_loopback():
    if [name for _, name in socket.if_nameindex()] != ["lo"]:
        raise RuntimeError("use bash scripts/loopback.sh with a private loopback-only network")


def fixture_response(content, method, path, headers, data):
    if headers.get("host") != "registry.npmjs.org" or "authorization" in headers or "npm-otp" in headers:
        raise AssertionError("unexpected host or credentials in registry traffic")
    if method == "POST" and path == "/-/npm/v1/security/advisories/bulk":
        # Unmocked optional installation audits have no fixture service.
        # Report a real failure rather than asserting a clean report.
        return Reply({"error": "offline audit service unavailable"}, 501)
    if method != "GET" or data:
        raise AssertionError(f"unexpected registry traffic: {method} {path}")
    package = unquote(path).removeprefix("/").removeprefix("@")
    if not re.fullmatch(r"[a-z0-9-]+(/[a-z0-9-]+)?", package):
        raise AssertionError(f"unexpected metadata path {package!r}")
    abbreviated = "application/vnd.npm.install-v1+json" in headers.get("accept", "")
    file = content / (package + ".min.json")
    if not abbreviated or not file.is_file():
        file = content / (package + ".json")
    if not file.resolve().is_relative_to(content) or not file.is_file():
        raise AssertionError(f"missing registry fixture: {path}")
    mime = "application/vnd.npm.install-v1+json" if file.name.endswith(".min.json") else "application/json"
    return Reply(file.read_bytes(), 200, {"content-type": mime, "cache-control": "public, max-age=600"})


@contextmanager
def fixture_registry(target, env):
    require_loopback()
    content = target / "workspaces/arborist/test/fixtures/registry-mocks/content"
    with tempfile.TemporaryDirectory(dir=target.parent) as directory:
        base = Path(directory)
        key, cert = base / "fixture.key", base / "fixture.pem"
        subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                        "-days", "1", "-subj", "/CN=registry.npmjs.org",
                        "-addext", "subjectAltName=DNS:registry.npmjs.org", "-keyout", key, "-out", cert],
                       cwd=base, env=env, check=True, capture_output=True, timeout=30)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)

        def dispatch(_, *args):
            return fixture_response(content, *args)

        with Registry(dispatch, tls=tls) as server:
            # Route TLS connections only. Keep URL, trust checks, request headers,
            # package selection, nock interceptors and all TAP assertions intact.
            shim = base / "transport.cjs"
            shim.write_text("""
const tls = require('node:tls')
const connect = tls.connect
tls.connect = function (options, ...args) {
  if (options?.host === 'registry.npmjs.org' && Number(options.port) === 443) {
    options = { ...options, host: '127.0.0.1', port: %d, servername: 'registry.npmjs.org' }
  }
  return connect.call(this, options, ...args)
}
""" % server.server.server_port)
            try:
                yield {**env, "NODE_EXTRA_CA_CERTS": str(cert), "NODE_OPTIONS": f'--require="{shim}"'}
            finally:
                print("Arborist registry fixture requests:", [r[:2] for r in server.requests], flush=True)
            paths = [unquote(r[1]) for r in server.requests if r[0] == "GET"]
            for required in ["/engine-specifying-test-package", "/@isaacs/testing-peer-dep-conflict-chain-a",
                             "/@isaacs/testing-peer-dep-conflict-chain-v"]:
                if required not in paths:
                    raise AssertionError(f"missing expected fixture request {required!r}")
