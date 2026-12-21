"""Read-only upload-pack endpoints bound to IPv4 loopback, backed by synthetic repositories."""

from contextlib import contextmanager
from pathlib import Path
import socketserver
import ssl
import subprocess
import threading

from check_tls import identity
from mock_registry import Registry, Reply


def git_env():
    return {"LC_ALL": "C", "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_OPTIONAL_LOCKS": "0", "GIT_ALLOW_PROTOCOL": ""}


class Daemon(socketserver.ThreadingTCPServer):
    request_queue_size = 256
    daemon_threads = False

    def __init__(self, base):
        self.errors = []
        self.requests = []
        self.base = base
        super().__init__(("127.0.0.1", 0), Upload)
        self.server_port = self.server_address[1]
        self.url = f"git://127.0.0.1:{self.server_port}/"

    def handle_error(self, request, client):
        import sys
        self.errors.append(sys.exc_info()[1])


class Upload(socketserver.StreamRequestHandler):
    rbufsize = 0

    def handle(self):
        # Read just the first pkt-line. Hand the live socket to upload-pack.
        def read(n):
            out = b""
            while len(out) < n:
                chunk = self.rfile.read(n - len(out))
                if not chunk:
                    raise EOFError("early end of Git request")
                out += chunk
            return out

        size = int(read(4), 16)
        if not 4 < size <= 4096:
            raise ValueError(size)
        cmd, *attrs = read(size - 4).decode().split("\0")
        self.server.requests.append((cmd, attrs))
        service, path = cmd.split(" ", 1)
        repo = self.server.base / path.removeprefix("/")
        if (service != "git-upload-pack" or not path.startswith("/") or
                repo.resolve().parent != self.server.base or not (repo / ".git").is_dir()):
            raise ValueError(cmd)
        env = git_env()
        if "version=2" in attrs:
            env["GIT_PROTOCOL"] = "version=2"
        p = subprocess.run(["/usr/bin/git", "upload-pack", "--strict", repo/".git"], cwd=self.server.base,
                           stdin=self.connection, stdout=self.connection, stderr=subprocess.PIPE,
                           env=env, timeout=30)
        if p.returncode:
            raise AssertionError((cmd, attrs, p.returncode, p.stderr))


def backend(base):
    def route(url, method, path, headers, body):
        if any(k in headers for k in ("authorization", "proxy-authorization", "cookie", "npm-otp")):
            raise AssertionError(headers)
        if path.startswith("/redirect/"):
            return Reply(b"", 302, {"location": url + path[len("/redirect/"):]})
        name, sep, query = path.partition("?")
        parts = name.split("/")
        if (len(parts) < 3 or parts[0] or not parts[1].isalpha() or not (base / parts[1] / ".git").is_dir()
                or (method, "/".join(parts[2:]), query) not in {
                    ("GET", "info/refs", "service=git-upload-pack"), ("POST", "git-upload-pack", "")}):
            raise AssertionError((method, path))
        env = {**git_env(), "GIT_PROJECT_ROOT": str(base), "GIT_HTTP_EXPORT_ALL": "1",
               "PATH_INFO": name, "QUERY_STRING": query, "REQUEST_METHOD": method,
               "CONTENT_LENGTH": str(len(body)), "CONTENT_TYPE": headers.get("content-type", ""),
               "HTTP_GIT_PROTOCOL": headers.get("git-protocol", ""), "REMOTE_ADDR": "127.0.0.1"}
        p = subprocess.run(["/usr/bin/git", "http-backend"], cwd=base, env=env,
                           input=body, capture_output=True, check=True, timeout=30)
        head, data = p.stdout.split(b"\r\n\r\n", 1)
        fields = {k.lower(): v for k, v in (s.split(": ", 1) for s in head.decode().splitlines())}
        if fields.get("status", "200") != "200":
            raise AssertionError((fields, p.stderr))
        return Reply(data, headers={"content-type": fields["content-type"]})
    return route


@contextmanager
def serve(base, protocol):
    base = Path(base).resolve()
    if protocol == "git":
        with Daemon(base) as server:
            thread = threading.Thread(target=server.serve_forever, args=(0.01,))
            thread.start()
            try:
                yield server, None
            finally:
                server.shutdown()
                thread.join()
        if server.errors:
            raise server.errors[0]
    else:
        tls = cert = None
        if protocol == "https":
            cert, key = identity(base, "git", git_env())
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(cert, key)
        elif protocol != "http":
            raise ValueError(protocol)
        with Registry(backend(base), tls) as server:
            yield server, cert
