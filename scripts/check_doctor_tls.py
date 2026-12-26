"""Exercise the real doctor CLI including its hard-coded Node release URL."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading

from check_cli import Case
from check_cache_verify import validate_marker
from check_doctor import GLOBAL, WITH_BIN, checked_times, controlled
from check_view import packument
from mock_registry import Registry, Reply, run_cli, compare_results
from reference import BIN
from test_ports import guard


def cert(base, *, registry=False):
    cert, key = base / "index.pem", base / "index.key"
    env = {"HOME": str(base), "PATH": "/usr/bin:/bin", "OPENSSL_CONF": os.devnull}
    domains = "DNS:nodejs.org" + (",DNS:registry.npmjs.org" if registry else "")
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                    "-days", "1", "-subj", "/CN=nodejs.org", "-addext", "subjectAltName=" + domains,
                    "-keyout", key, "-out", cert], cwd=base, env=env, check=True, capture_output=True, timeout=30)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(cert, key)
    return cert, tls


def proxy(tls, routes=None):
    # Terminate the tunnel locally. This handler has no forwarding code.
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *_):
            pass

        def do_CONNECT(self):
            self.server.tunnels.append((self.path, dict(self.headers)))
            if self.path != "nodejs.org:443" and not (routes is not None and self.path == "registry.npmjs.org:443"):
                self.send_error(403)
                return
            self.send_response_only(200, "Connection established")
            self.end_headers()
            self.wfile.flush()
            with tls.wrap_socket(self.connection, server_side=True) as sock:
                Response(sock, self.client_address, self.server)
            self.close_connection = True

    class Response(Handler):
        def do_GET(self):
            headers = {k.lower(): v for k, v in self.headers.items()}
            if len(headers) != len(self.headers.items()):
                self.send_error(400)
                return
            self.server.received.append((self.path, headers))
            if routes is None:
                data, status = self.server.data, 200
            else:
                reply = routes.get((headers["host"], self.path))
                if reply is None:
                    self.send_error(403)
                    return
                data, status = json.dumps(reply.body).encode(), reply.status
            self.send_response_only(status)
            self.send_header("content-length", str(len(data)))
            self.send_header("content-type", "application/json")
            self.send_header("cache-control", "no-store")
            self.send_header("connection", "close")
            self.end_headers()
            self.wfile.write(data)
            self.close_connection = True

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.received, server.tunnels = [], []
    return server


def samples():
    old = [{"version": "v12.22.0", "lts": "Erbium"}]
    new = [{"version": "v60.1.0", "lts": "Future"}]
    for cmd in ["doctor versions", "doctor versions --json", "doctor versions --color=always",
                "doctor versions --silent", "doctor", "doctor --json"]:
        for latest, index in [("12.2.3", old), ("18.0.0", new)]:
            yield cmd, Reply(packument("npm", (latest,), latest)), json.dumps(index).encode()
    for reply in [Reply({"error": "no npm"}, 404), Reply({"error": "busy"}, 503), Reply({})]:
        yield "doctor versions", reply, b"[]"
    yield "doctor versions", Reply(packument("npm")), b"not JSON"
    yield "doctor versions", Reply(packument("npm")), b"{}"
    for challenge in ["OTP", "ipaddress", "Bearer"]:
        yield "doctor versions", Reply({}, 401, {"www-authenticate": challenge}), b"[]"
    yield "doctor versions", Reply(b"not JSON"), b"[]"


def compare_sample(i, sample, npm, binary, isolated_env, base, leaf, server):
    cmd, reply, server.data = sample
    root = base / "project"
    opts = {**WITH_BIN, "HTTPS_PROXY": f"http://127.0.0.1:{server.server_port}", "NO_PROXY": "127.0.0.1"}
    case = Case(cmd, dirs=GLOBAL, env=opts,
                files={"home/.npmrc": f"cafile={leaf}\n//nodejs.org/:_authToken=TEST-ONLY\n"})
    results = []
    terminals = []
    with Registry(lambda *args: Reply() if args[2] == "/-/ping" else reply) as registry:
        ports = [registry.server.server_port, server.server_port]
        for name, program in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                              ("vnpm", [binary])]:
            server.received.clear()
            server.tunnels.clear()
            result = run_cli(registry, root, case, guard(ports, program), isolated_env)
            raw = BIN.parent / "doctor-raw" / f"tls-{i}-{name}"
            raw.mkdir(parents=True, exist_ok=True)
            (raw / "stdout").write_bytes(result.stdout)
            (raw / "stderr").write_bytes(result.stderr)
            (raw / "tunnel.json").write_text(json.dumps([server.tunnels, server.received]))
            if "versions" not in cmd:
                validate_marker(result.files, result.start, result.end, raw)
            if len(server.received) != 1 or len(server.tunnels) != 1 or not result.requests:
                raise AssertionError((name, cmd, result.stdout, result.stderr, server.received, server.tunnels))
            [(url, headers)] = server.received
            if url != "/dist/index.json" or headers["host"] != "nodejs.org" or "authorization" in headers:
                raise AssertionError(server.received)
            results.append(result.result())
            terminals.append((list(server.tunnels), list(server.received)))
            shutil.rmtree(root)
    compare_results(f"doctor TLS {i} {cmd}", *results)
    if terminals[0] != terminals[1]:
        raise AssertionError(terminals)


class DefaultRegistry:
    """Leave npm's registry at its default, served entirely inside the TLS stub."""

    url = "https://registry.npmjs.org/"

    def __init__(self):
        self.requests = []

    def env(self, offline=False):
        return {"npm_config_fetch_retries": "0", "npm_config_offline": "false"}


def default_checks(npm, binary, isolated_env, base):
    leaf, tls = cert(base, registry=True)
    ping = ("registry.npmjs.org", "/-/ping")
    routes = {ping: Reply(),
              ("registry.npmjs.org", "/npm"): Reply(packument("npm", ("12.2.3",), "12.2.3")),
              ("nodejs.org", "/dist/index.json"): Reply([{"version": "v12.22.0", "lts": "Erbium"}])}
    cases = ["doctor", "doctor --color=always", "doctor --silent", "doctor --loglevel=info",
             "doctor ping --silent", "doctor ping --silent --json",
             "doctor --proxy=ssh://proxy.invalid", "doctor --proxy=ssh://127.0.0.1:5 --color=always",
             "doctor --proxy=ssh://proxy.invalid --loglevel=info", "doctor cache --loglevel=info"]
    with proxy(tls, routes) as server:
        th = threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True)
        th.start()
        try:
            for i, cmd in enumerate(cases):
                failed_ping = cmd.startswith("doctor ping")
                bad_proxy = "--proxy=" in cmd
                needed = [] if bad_proxy or cmd.startswith("doctor cache") else [ping] if failed_ping else list(routes)
                routes[ping] = Reply({}, 404 if failed_ping else 200)
                ports = [server.server_port] if needed else []
                opts = {"HTTPS_PROXY": f"http://127.0.0.1:{server.server_port}", "NO_PROXY": ""} if needed else {}
                case = controlled(cmd, env=opts, files={"home/.npmrc": f"cafile={leaf}\n"})
                root = base / "fixture"
                results = []
                for name, program in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                                      ("vnpm", [binary])]:
                    server.received.clear()
                    server.tunnels.clear()
                    result = run_cli(DefaultRegistry(), root, case, guard(ports, program), isolated_env)
                    raw = BIN.parent / "doctor-raw" / f"default-{i}-{name}"
                    raw.mkdir(parents=True, exist_ok=True)
                    (raw / "stdout").write_bytes(result.stdout)
                    (raw / "stderr").write_bytes(result.stderr)
                    (raw / "tunnel.json").write_text(json.dumps([server.tunnels, server.received]))
                    if result.code != int(failed_ping or bad_proxy):
                        raise AssertionError((cmd, name, result.code, result.stdout, result.stderr))
                    if [(h["host"], p) for p, h in server.received] != needed or (
                            [p for p, _ in server.tunnels] != [host + ":443" for host, _ in needed]):
                        raise AssertionError((cmd, name, server.tunnels, server.received))
                    if any("authorization" in h for _, h in server.received):
                        raise AssertionError("unexpected doctor request credentials")
                    if failed_ping:
                        if "--json" in cmd:
                            if b"Check logs or disable silent mode for recommendations." not in result.stdout:
                                raise AssertionError((cmd, result.stdout))
                        elif result.stdout or result.stderr:
                            raise AssertionError((cmd, result.stdout, result.stderr))
                    else:
                        validate_marker(result.files, result.start, result.end, raw)
                        if "--loglevel=info" in cmd:
                            marker = int((raw / "_lastverified").read_bytes())
                            result.stderr = checked_times(result.stderr, result.start, result.end, marker,
                                                          2 if needed else 0)
                    results.append((*result.result()[:4], (list(server.tunnels), list(server.received))))
                    shutil.rmtree(root)
                compare_results(f"doctor default {cmd}", *results)
        finally:
            server.shutdown()
            th.join()
    return len(cases)


def check_versions(npm, binary, isolated_env):
    count = 0
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        base = Path(temp)
        leaf, tls = cert(base)
        with proxy(tls) as server:
            th = threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True)
            th.start()
            try:
                with Registry(lambda *_: Reply()) as reg:
                    # Reject even loopback connects to ports outside the allow list.
                    verify = "import socket, errno, sys; s=socket.socket(); " \
                             "sys.exit(s.connect_ex(('127.0.0.1', int(sys.argv[1]))) != errno.EACCES)"
                    subprocess.run(guard([server.server_port], [sys.executable, "-I", "-c", verify,
                                                               str(reg.server.server_port)]),
                                   cwd=base, env={}, check=True, timeout=10)
                    offline = run_cli(reg, base / "offline", Case("doctor versions"),
                                      guard([], [binary]), isolated_env, offline=True)
                    if offline.code != 1 or offline.requests or offline.stdout.count(b"only-if-cached") != 2:
                        raise AssertionError(offline.result())
                for i, sample in enumerate(samples()):
                    compare_sample(i, sample, npm, binary, isolated_env, base, leaf, server)
                    count += 1
            finally:
                server.shutdown()
                th.join()
        count += default_checks(npm, binary, isolated_env, base)
    print(f"doctor versions: {count} CLI cases match through loopback TLS.")
