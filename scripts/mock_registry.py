"""Loopback-only registry for differential tests. Routes and payloads are local fixtures."""

from dataclasses import dataclass, field
from http.server import BaseHTTPRequestHandler, HTTPServer, ThreadingHTTPServer
import json
import threading


@dataclass
class Reply:
    body: object = field(default_factory=dict)
    status: int = 200
    headers: dict = field(default_factory=lambda: {"cache-control": "no-store"})
    content_length: bool = True


class Registry:
    def __init__(self, route, tls=None, *, accept_order=False, listener=None):
        self.route = route
        self.requests = []
        self.errors = []
        registry = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            # Flush short fixtures and their HTTP headers in one write. In
            # npm's search pipeline a later body event can throw outside
            # the promise that reports a malformed search hit.
            wbufsize = 65536

            def log_message(self, *_):
                pass

            def handle_request(self):
                body = self.rfile.read(int(self.headers.get("content-length", 0)))
                headers = {k.lower(): v for k, v in self.headers.items()}
                if len(headers) != len(self.headers.items()):
                    registry.errors.append(AssertionError("unexpected duplicate request headers"))
                record = (self.command, self.path, headers, body)
                registry.requests.append(record)
                try:
                    reply = registry.route(registry.url, *record)
                    data = reply.body
                    if not isinstance(data, bytes):
                        data = json.dumps(data, separators=(",", ":"), ensure_ascii=False).encode()
                except Exception as exc:
                    registry.errors.append(exc)
                    self.send_error(500)
                    return
                self.send_response_only(reply.status)
                if "content-type" not in reply.headers:
                    self.send_header("content-type", "application/json")
                for name, value in reply.headers.items():
                    self.send_header(name, str(value))
                # A lengthless fixture is delimited by the connection close
                # below, as in a registry that streams an unknown-size body.
                if reply.content_length:
                    self.send_header("content-length", str(len(data)))
                self.send_header("connection", "close")
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(data)
                self.close_connection = True

            do_GET = do_HEAD = do_POST = do_PUT = do_DELETE = do_PATCH = handle_request

        # Each connection handles exactly one request. When comparing
        # prefetch order, dispatch in accept order so Python worker threads
        # cannot race to record two already queued requests in reverse.
        server = HTTPServer if accept_order else ThreadingHTTPServer
        if listener is None:
            self.server = server(("127.0.0.1", 0), Handler)
        else:
            address = listener.getsockname()
            if address[0] != "127.0.0.1" or not tls:
                raise ValueError("expected a private TLS listener")
            self.server = server(address, Handler, bind_and_activate=False)
            self.server.socket.close()
            self.server.socket = listener
            self.server.server_name, self.server.server_port = address
            self.server.request_queue_size = 256
            self.server.server_activate()
        if tls is not None:
            self.server.socket = tls.wrap_socket(self.server.socket, server_side=True)
        scheme = "https" if tls is not None else "http"
        self.url = f"{scheme}://127.0.0.1:{self.server.server_port}/"
        self.thread = threading.Thread(target=self.server.serve_forever, args=(0.01,), daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *_):
        self.server.shutdown()
        self.thread.join()
        self.server.server_close()
        if self.errors:
            raise self.errors[0]

    def env(self, offline=False):
        return {"npm_config_registry": self.url, "npm_config_fetch_retries": "0",
                "npm_config_offline": "true" if offline else "false"}



@dataclass
class Observation:
    code: int
    stdout: bytes
    stderr: bytes
    files: dict
    requests: list
    start: int
    end: int

    def result(self):
        return self.code, self.stdout, self.stderr, self.files, self.requests


def run_cli(server, base, case, cmd, isolated_env, offline=False, *, stdin=None):
    import shlex
    import subprocess
    import time
    from check_cli import fixture, snapshot

    base.mkdir()
    cwd, env = fixture(case, base, isolated_env)
    env.update(server.env(offline))
    args = shlex.split(case.args) if isinstance(case.args, str) else case.args
    args = [v.replace("{URL}", server.url) for v in args]
    server.requests.clear()
    start = time.time_ns() // 1_000_000
    result = subprocess.run([*cmd, *args], cwd=cwd, env=env, stdin=stdin, capture_output=True, timeout=40)
    end = time.time_ns() // 1_000_000
    return Observation(result.returncode, result.stdout, result.stderr, snapshot(base),
                       list(server.requests), start, end)


def compare_results(label, a, b):
    if a == b:
        return
    lines = [label]
    for field, expected, got in zip(["exit", "stdout", "stderr", "files", "requests"], a, b, strict=True):
        if expected == got:
            continue
        if field == "files":
            for key in sorted(expected.keys() | got.keys()):
                if expected.get(key) != got.get(key):
                    lines.append(f"{key}: {str(expected.get(key))[:600]} != {str(got.get(key))[:600]}")
        else:
            lines.append(f"{field}: {str(expected)[:1000]} != {str(got)[:1000]}")
    raise AssertionError("\n".join(lines))
