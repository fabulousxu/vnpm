"""Compare the optional Linux libcurl reader with /usr/bin/curl on loopback."""

import base64
import gzip
from http.client import responses
from http.server import HTTPServer, BaseHTTPRequestHandler
import json
from pathlib import Path
import subprocess
import tempfile
from threading import Thread
import zlib

from check_cli import snapshot
from mock_registry import Registry, Reply
from reference import BIN, isolated_env
from test_ports import guard


def examples():
    block = bytes(range(256)) * 4097
    for size in (0, 1, 16383, 16384, 16385, 65536, 1048577):
        yield 200, block[:size], None, block[:size]
    for codec, encode in (("gzip", lambda s: gzip.compress(s, mtime=0)), ("deflate", zlib.compress)):
        yield 200, block, codec, encode(block)
        yield 200, None, codec, b"not compressed"
    for status in (204, 302, 304, 404, 429, 503):
        body = b"" if status in (204, 304) else b'{"error":"test"}'
        yield status, body, None, body


def check_truncation(binary, logs, root, env):
    # Deliberately end a successful HTTP response before the declared
    # size. Transport errors must discard the prefix and never retry via
    # the executable if the in-process read has already started.
    seen = []

    class Short(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_GET(self):
            seen.append((self.command, self.path, self.headers["pacote-req-type"]))
            self.send_response_only(200)
            self.send_header("content-length", "12")
            self.send_header("connection", "close")
            self.end_headers()
            self.wfile.write(b"prefix")
            self.close_connection = True

    with HTTPServer(("127.0.0.1", 0), Short) as server:
        port = server.server_port
        url = f"http://127.0.0.1:{port}/read"
        options = json.dumps({"url": url, "headers": {"pacote-req-type": "tarball"}, "cache": str(root / "cache")})
        inputs = json.dumps([options]).encode()
        thread = Thread(target=server.serve_forever, args=(0.01,))
        thread.start()
        try:
            for label, argv, code, expected in (
                ("curl", ["/usr/bin/curl", "--disable", "--silent", "--show-error", "--max-time", "30",
                          "-H", "pacote-req-type: tarball", url], 18, b"prefix"),
                ("reader", [binary, "packageRead"], 0,
                 [["error", "EFETCH", "request to " + url + " failed, reason: transport failed"]]),
                ("client", [binary, "fetch"], 0, [["error", "EFETCH"]]),
            ):
                seen.clear()
                proc = subprocess.run(guard([port], argv), cwd=root, env=env, capture_output=True,
                                      input=inputs if label != "curl" else b"", timeout=35)
                (logs / f"short-{label}.out").write_bytes(proc.stdout)
                (logs / f"short-{label}.err").write_bytes(proc.stderr)
                (logs / f"short-{label}.status").write_text(str(proc.returncode))
                result = proc.stdout if label == "curl" else json.loads(proc.stdout)
                if (seen != [("GET", "/read", "tarball")] or proc.returncode != code or
                        bool(proc.stderr) != bool(code) or result != expected):
                    raise AssertionError((logs, label, seen, proc.returncode, proc.stdout, proc.stderr))
        finally:
            server.shutdown()
            thread.join()
    if any(p.is_file() for p in (root / "cache").rglob("*")):
        raise AssertionError((logs, "incomplete package cached"))


def check_package_read(binary):
    raw = BIN.parent / "package-read-raw"
    raw.mkdir(exist_ok=True)
    logs = Path(tempfile.mkdtemp(dir=raw))
    cases = list(examples())
    routes = {}
    for i, (status, _, codec, wire) in enumerate(cases):
        headers = {"cache-control": "no-store", "x-test": "a:b"}
        if codec:
            headers["content-encoding"] = codec
        if status == 302:
            headers["location"] = "/next"
        routes[f"/@test%2fname/read-{i}"] = Reply(wire, status, headers)

    with Registry(lambda _, method, path, headers, body: routes[path]) as server, tempfile.TemporaryDirectory() as td:
        root = Path(td)
        env = isolated_env(root)
        before = snapshot(root)
        port = server.server.server_port
        spec = []
        expected = []
        for i, (path, reply) in enumerate(routes.items()):
            url = server.url + path[1:]
            fields = {"pacote-req-type": "packument" if i % 2 else "tarball",
                      "accept": "application/json" if i % 2 else "*/*", "user-agent": "vnpm-test",
                      "connection": "keep-alive", "accept-encoding": "gzip,deflate",
                      "x-test": 'quoted "value" with a \\ separator'}
            spec.append(json.dumps({"url": url, "headers": fields}))
            lines = ["url = " + json.dumps(url)]
            lines.extend("header = " + json.dumps(f"{k}: {v}") for k, v in fields.items())
            args = ["/usr/bin/curl", "--disable", "--silent", "--show-error", "--globoff", "--http1.1",
                    "--proto", "=http,https", "--include", "--compressed", "--suppress-connect-headers",
                    "--max-time", "30", "--config", "-"]
            cli = subprocess.run(guard([port], args), cwd=root, env=env,
                                 input=("\n".join(lines) + "\n").encode(), capture_output=True, timeout=35)
            (logs / f"{i}.out").write_bytes(cli.stdout)
            (logs / f"{i}.err").write_bytes(cli.stderr)
            (logs / f"{i}.status").write_text(str(cli.returncode))
            if len(server.requests) != i + 1:
                raise AssertionError((logs, path, server.requests))
            sent = {"host": f"127.0.0.1:{port}", **fields}
            if server.requests[-1] != ("GET", path, sent, b""):
                raise AssertionError((logs, path, server.requests[-1]))
            status, data, _, wire = cases[i]
            if data is None:
                if cli.returncode != 61 or not cli.stderr:
                    raise AssertionError((logs, path, cli.returncode, cli.stderr))
                expected.append(["error", "EFETCH", "request to " + url + " failed, reason: transport failed"])
                continue
            reason = responses[status]
            headers = {"content-type": "application/json", **reply.headers,
                       "content-length": str(len(wire)), "connection": "close"}
            head = [f"HTTP/1.1 {status} {reason}", *(f"{k}: {v}" for k, v in headers.items()), "", ""]
            if cli.returncode or cli.stderr or cli.stdout != "\r\n".join(head).encode() + data:
                raise AssertionError((logs, path, cli.returncode, cli.stdout[:256], cli.stderr))
            expected.append({"url": url, "status": status, "reason": reason, "headers": list(map(list, headers.items())),
                             "body": base64.b64encode(data).decode()})
        requests = list(server.requests)
        server.requests.clear()
        # These ineligible inputs must produce no extra requests.
        for fields in ({}, {"pacote-req-type": "other"}, {"pacote-req-type": "tarball", "cookie": "test"}):
            spec.append(json.dumps({"url": server.url + "unexpected", "headers": fields}))
            expected.append(None)
        inputs = json.dumps(spec).encode()
        proc = subprocess.run(guard([port], [binary, "packageRead"]), cwd=root, env=env, input=inputs,
                              capture_output=True, timeout=60)
        (logs / "inputs").write_bytes(inputs)
        (logs / "stdout").write_bytes(proc.stdout)
        (logs / "stderr").write_bytes(proc.stderr)
        (logs / "status").write_text(str(proc.returncode))
        for label, rows in (("curl", requests), ("libcurl", server.requests)):
            (logs / (label + ".json")).write_text(json.dumps([(m, p, h, b.hex()) for m, p, h, b in rows]))
        if proc.returncode or proc.stderr or snapshot(root) != before:
            raise AssertionError((logs, proc.returncode, proc.stderr[:500]))
        for i, (a, b) in enumerate(zip(expected, json.loads(proc.stdout), strict=True)):
            if a is not None and b is None:
                raise AssertionError((logs, i, "native reader unavailable, check curl headers and system libcurl"))
            if a != b:
                raise AssertionError((logs, i, str(a)[:500], str(b)[:500]))
        if server.requests != requests:
            raise AssertionError((logs, "different request sequence"))
        check_truncation(binary, logs, root, env)
    print(f"HTTP package reads: {len(cases)} curl/libcurl comparisons, one short transfer and 3 exclusions match.")
