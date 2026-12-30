"""Git-over-SSH on loopback with ephemeral keys and no system login or SSH config."""

from contextlib import contextmanager
import json
from pathlib import Path
import socketserver
import subprocess
import tempfile
import threading
import time

from check_cli import Case, fixture, snapshot
from check_git_remote import execute
from check_git_source import assert_cleanup_boundary, source
from reference import BIN, ROOT, isolated_env
from test_ports import guard
from git_fixture import git_env

# Give the upstream child the same test-only environment. vnpm builds its
# own fixed SSH command, ignoring any Git transport configuration.
REFERENCE = ("/usr/bin/ssh -F /dev/null -T -a -x -oBatchMode=yes -oStrictHostKeyChecking=yes "
             "-oClearAllForwardings=yes -oUpdateHostKeys=no -oGlobalKnownHostsFile=/dev/null "
             "'-oUserKnownHostsFile=${HOME}/.ssh/known_hosts' -oIdentityFile=none "
             "-oPreferredAuthentications=publickey")


class Connection(socketserver.BaseRequestHandler):
    def handle(self):
        with self.server.completed:
            self.accepted()

    def accepted(self):
        base = self.server.base
        proc = subprocess.run([base / "receiver"], stdin=self.request, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, cwd=base, env=git_env(), timeout=25)
        self.server.requests.extend(proc.stdout.decode().splitlines())
        self.server.results.append((proc.returncode, proc.stderr))


class Server(socketserver.TCPServer):
    def handle_error(self, request, client):
        import sys
        self.errors.append(sys.exc_info()[1])

    def __init__(self, base):
        self.completed = threading.Lock()
        self.base = base
        self.errors = []
        self.requests = []
        self.results = []
        super().__init__(("127.0.0.1", 0), Connection)
        self.server = self
        self.server_port = self.server_address[1]
        self.url = f"git+ssh://git@127.0.0.1:{self.server_port}/source"

    def wait(self):
        # OpenSSH can return after reading the exit status but before
        # Python has recorded the receiver's final status and request.
        with self.completed:
            if self.errors:
                raise AssertionError(self.errors)

    def known_hosts(self, key="host"):
        public = (self.base / (key + ".pub")).read_text()
        return f"[127.0.0.1]:{self.server_port} {public}"


@contextmanager
def serve(base):
    env = {**git_env(), "HOME": str(base), "TMPDIR": str(base), "SSH_AUTH_SOCK": str(base / "agent")}

    def run(*cmd):
        subprocess.run(cmd, cwd=base, env=env, check=True, timeout=20, stdin=subprocess.DEVNULL)

    run("cc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
        Path(__file__).with_name("git_ssh_fixture.c").resolve(), "-lssh", "-o", "receiver")
    for key in ["host", "client"]:
        run("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "fixture", "-f", key)
    with subprocess.Popen(["ssh-agent", "-D", "-a", env["SSH_AUTH_SOCK"]], cwd=base, env=env,
                          stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL) as agent:
        try:
            for _ in range(500):
                if (base / "agent").is_socket():
                    break
                if agent.poll() is not None:
                    raise AssertionError("fixture agent exited")
                time.sleep(.01)
            run("ssh-add", "-q", "client")
            with Server(base) as server:
                worker = threading.Thread(target=server.serve_forever, args=(.03,))
                worker.start()
                try:
                    yield server
                finally:
                    server.shutdown()
                    worker.join()
                if server.errors:
                    raise AssertionError(server.errors)
        finally:
            agent.terminate()


def transport(server, lean):
    return {"SSH_AUTH_SOCK": str(server.base / "agent"),
            "GIT_SSH_COMMAND": "/usr/bin/false" if lean else REFERENCE,
            "GIT_SSH_VARIANT": "simple" if lean else "ssh"}


def read_manifest(npm, server, spec, dest, lean):
    label = "vnpm" if lean else "npm"
    case = Case([], env={"GIT_ALLOW_PROTOCOL": "ssh", "GIT_CONFIG_NOSYSTEM": "1", **transport(server, lean)},
                files={"home/.ssh/known_hosts": server.known_hosts()})
    with tempfile.TemporaryDirectory(dir=server.base) as td:
        work = Path(td)
        cwd, env = fixture(case, work, isolated_env)
        cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/arb-git-ssh.cjs", npm, label, spec]
        start = len(server.requests)
        proc = subprocess.run(guard([server.server_port], cmd), cwd=cwd, env=env, capture_output=True, timeout=40)
        server.wait()
        (dest / label).write_bytes(proc.stdout)
        calls = server.requests[start:]
        if proc.returncode or proc.stderr or not proc.stdout or calls != ["git-upload-pack '/source'"] * 2:
            raise AssertionError((dest, label, proc.returncode, proc.stderr, calls))
        return proc.stdout, snapshot(work)


def check_git_ssh_api(npm, env):
    from check_api_pack_git import execute as pack
    from check_api_pack_network import exact

    parent = BIN.parent / "differential"
    parent.mkdir(exist_ok=True, parents=True)
    dest = Path(tempfile.mkdtemp(prefix="git-ssh-api-", dir=parent))
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base = Path(td)
        ids = source(base / "source", env)
        before = snapshot(base / "source")
        with serve(base) as server:
            def call(label, suffix, opts, original):
                return pack(npm, base, dest / label, server.url + suffix, opts, original, server, None, "ssh")

            count = exact(call, "ssh", ids)
            for i, suffix in enumerate(["#main", "#semver:^1", "#" + ids[0] + "::path:sub"]):
                folder = dest / f"manifest-{i}"
                folder.mkdir()
                spec = server.url + suffix
                if read_manifest(npm, server, spec, folder, False) != read_manifest(npm, server, spec, folder, True):
                    raise AssertionError(("Arborist manifest, log or files differ", folder))
            if count != 44 or server.results != [(0, b"")] * len(server.requests):
                raise AssertionError((dest, count, server.results))
        if before != snapshot(base / "source"):
            raise AssertionError("SSH pack changed its source")
    print(f"Git over SSH library: {count} pack and 3 Arborist manifest comparisons in {dest}")


def check_git_ssh(npm, env, binary, isolated_env):
    from check_git_install import APP, HIDDEN, PUBLIC
    from check_git_modules import putlinks

    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base = Path(td)
        ids = source(base / "source", env)
        child = source(base / "lib", env)[0]
        prior = snapshot(base / "source"), snapshot(base / "lib")
        with serve(base) as server:
            url = server.url
            command = "--allow-git=all --ignore-scripts --json"
            host = {"home/.ssh/known_hosts": server.known_hosts()}
            pairs, residues = [], {}

            def read(key, cmd, lean, files=None, opts=None, drain=False, denied=False):
                start = len(server.results)
                row, calls = execute(npm, binary, isolated_env, server, None, "ssh", base / "case",
                                     key, cmd, lean, {**transport(server, lean), **(opts or {})},
                                     {**host, **(files or {})}, drain)
                expected = [(3, b"")] if denied else [(0, b"")] * len(calls)
                if server.results[start:] != expected:
                    raise AssertionError((key, lean, server.results[start:], expected))
                return row, calls

            def pair(name, cmd, count, *, files=None, fails=False, lib=False):
                key = "ssh-" + name
                calls = ["git-upload-pack '/source'"] * count
                if lib:
                    calls.append("git-upload-pack '/lib'")
                a, first = read(key, cmd, False, files)
                b, second = read(key, cmd, True, files)
                if first != calls or second != calls or b[0] != int(fails):
                    raise AssertionError((key, a[:3], b[:3], first, second))
                if not fails and cmd.startswith(("install ", "ci ", "pack ")):
                    left = assert_cleanup_boundary(key, a, b)
                    if left:
                        residues[key] = left
                    a, drained = read(key + "-drained", cmd, False, files, drain=True)
                    if drained != calls:
                        raise AssertionError((key, drained, calls))
                if a != b:
                    changes = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
                    raise AssertionError((key, a[:3], b[:3], changes[:10]))
                pairs.append(key)
                return b[3]

            pair("disabled", f"view --allow-git=none --ignore-scripts --json {url}", 0, fails=True)
            pair("root", f"view --allow-git=root --ignore-scripts --json {url}#HEAD", 2)
            pair("range", f"view {command} {url}#semver:^1", 2)
            pair("implicit", f"view {command} {url}#path:sub", 2)
            pair("absent", f"view {command} {url}#absent", 2, fails=True)
            pair("no-range", f"view {command} {url}#semver:^7", 1, fails=True)
            pair("cache", f"cache add {command} {url}#semver:^1", 2, fails=True)
            pair("pack", f"pack {command} {url}#v1.0.0", 4)
            locks = []
            for name, spec, resolved, version in [
                    ("sample", "#main", "#" + ids[-1], "2.0.0"),
                    ("inner", "#" + ids[1] + "::path:sub", "#" + ids[1] + "::path:sub", "1.2.0")]:
                row = pair("install-" + name, f"install --no-progress {command} {url}{spec}", 4)
                for lock in (PUBLIC, HIDDEN):
                    item = json.loads(row[lock][2])["packages"]["node_modules/" + name]
                    if item["resolved"] != url + resolved or item["version"] != version:
                        raise AssertionError((lock, item))
                locks.append((name, row))
            if prior != (snapshot(base / "source"), snapshot(base / "lib")):
                raise AssertionError("SSH install changed its source")
            # Advance main after install. ci must use the lock and never
            # fetch the newly introduced submodule from the branch tip.
            putlinks(base / "source", env, [("pkg", "../lib", child)])
            before = snapshot(base / "source"), snapshot(base / "lib")
            for name, row in locks:
                files = {k: row[k][2] for k in (APP, PUBLIC)}
                clean = pair("ci-" + name, f"ci {command}", 2, files=files)
                for key in [APP, PUBLIC, HIDDEN, f"project/node_modules/{name}/package.json"]:
                    if row[key] != clean[key]:
                        raise AssertionError((name, key, clean[key]))
            pair("child", f"view {command} {url}#HEAD::path:pkg", 2, lib=True)

            for key, code, arg, files, opts, connect in [
                    ("offline", "ENOTCACHED", "--offline", {}, {}, False),
                    ("no-agent", "EGIT", "", {}, {"SSH_AUTH_SOCK": None}, False),
                    ("no-key", "EGIT", "", {"home/.ssh/known_hosts": ""}, {}, True),
                    ("wrong-key", "EGIT", "", {"home/.ssh/known_hosts": server.known_hosts("client")}, {}, True)]:
                cmd = f"install --no-progress {command} {arg} {url}"
                row, calls = read("ssh-" + key, cmd, True, files, opts, denied=connect)
                if (row[0] != 1 or code.encode() not in row[2] or calls or
                        row[3]["home/.ssh/known_hosts"][2] != {**host, **files}["home/.ssh/known_hosts"].encode() or
                        row[3][APP][2] != b'{"name":"here","version":"1.2.3"}' or
                        any(k.startswith(("project/node_modules", PUBLIC)) for k in row[3])):
                    raise AssertionError((key, row[:3], calls))
            if before != (snapshot(base / "source"), snapshot(base / "lib")) or len(pairs) != 13:
                raise AssertionError(("SSH source changed or incomplete comparisons", pairs))
        print(f"Git over SSH CLI: {len(pairs)-len(residues)} exact, 4 guards, "
              f"separate upstream temporary file counts {residues}")
