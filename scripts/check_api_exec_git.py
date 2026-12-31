"""libnpmexec installs from synthetic, read-only Git services on loopback."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_cli import snapshot
from check_exec_git import exec_source
from check_exec_sources import check_marker
from check_fetch import normalize_cache
from check_git_remote import endpoint
from check_git_ssh import serve as serve_ssh, transport
from git_fixture import git_env, serve
from reference import BIN, ROOT, isolated_env
from test_ports import guard


def execute(npm, base, server, protocol, raw, spec, lean, options=None, packages=False, *, move=False):
    label = "vnpm" if lean else "npm"
    dest = raw / label
    dest.mkdir(parents=True)
    work = base / "work"
    work.mkdir()
    env = isolated_env(work)
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL=protocol, GIT_TERMINAL_PROMPT="0")
    project = work / "project"
    (project / "package.json").write_text('{"name":"example","version":"1.0.0"}')
    if protocol == "ssh":
        env.update(transport(server, lean))
        home = work / "home/.ssh"
        home.mkdir()
        (home / "known_hosts").write_text(server.known_hosts())
    if protocol == "https":
        cert = str(base / "git.pem")
        env.update(GIT_SSL_CAINFO=cert)
        options = {**(options or {}), "cafile": cert}
    cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/exec-git.cjs", npm, label]
    data = json.dumps({"spec": spec, "options": options or {}, "packages": packages, "move": move}).encode()
    (dest / "input").write_bytes(data)
    if protocol == "file":
        if server is not None:
            raise AssertionError("local Git does not need a server")
        ports = []
    else:
        offset = len(server.requests)
        ports = [(server.server if protocol in {"http", "https"} else server).server_port]
    start = time.time_ns() // 1_000_000
    proc = subprocess.run(guard(ports, cmd), input=data, capture_output=True, cwd=project, env=env, timeout=45)
    end = time.time_ns() // 1_000_000
    if protocol == "ssh":
        server.wait()
    traffic = [] if protocol == "file" else server.requests[offset:]
    (dest / "requests").write_text(repr(traffic))
    (dest / "stdout").write_bytes(proc.stdout)
    (dest / "stderr").write_bytes(proc.stderr)
    (dest / "exit").write_text(str(proc.returncode))
    files = normalize_cache(snapshot(work), dest / "cache", start, end, pacote=True)
    (dest / "tree").write_text(repr(files))
    shutil.rmtree(work)
    if proc.returncode or proc.stderr:
        raise AssertionError((dest, proc.returncode, proc.stderr))
    return proc.returncode, proc.stdout, proc.stderr, files, traffic


def git(repo, *args):
    return subprocess.check_output(["/usr/bin/git", "-c", "user.name=Test", "-c", "user.email=test@localhost", *args],
                                   cwd=repo, env=git_env(), stderr=subprocess.PIPE, timeout=10).decode().strip()


def project(repo):
    from check_exec_sources import program
    first = exec_source(repo)
    git(repo, "branch", "moving", first)
    (repo / "sub").mkdir()
    (repo / "sub/package.json").write_bytes((repo / "package.json").read_bytes())
    (repo / "sub/index.js").write_text(program("sub"))
    (repo / "index.js").write_text(program("latest"))
    git(repo, "add", "index.js", "sub")
    git(repo, "commit", "-m", "second fixture")
    git(repo, "tag", "v1.0.0")
    return first, git(repo, "rev-parse", "HEAD")


class Move(list):
    def __init__(self, repo):
        super().__init__()
        self.repo = repo

    def append(self, request):
        if len(self) == 2:
            git(self.repo, "branch", "-f", "moving", "main")
        super().append(request)

def installed(data, url, marker, suffix):
    check_marker(data, "", marker, b"""[6,"first","","two words","a'b"]""")
    result = json.loads(data[1])
    if result["result"]["ok"]["code"] != 0 or result["events"] != [["start"], ["end"]]:
        raise AssertionError(result)
    files = data[3]
    dirs = [p.removesuffix("package-lock.json") for p in files if p.endswith("/package-lock.json")]
    if len(dirs) != 1:
        raise AssertionError(dirs)
    for name in ("package-lock.json", "node_modules/.package-lock.json"):
        packages = json.loads(files[dirs[0] + name][2])["packages"]
        if packages["node_modules/exec-test"]["resolved"] != url + "#" + suffix:
            raise AssertionError((name, packages))
    tool = dirs[0] + "node_modules/exec-test/index.js"
    if files[tool][1] != 0o755 or f"exec-{marker}.txt".encode() not in files[tool][2]:
        raise AssertionError(files[tool])

def compare(npm, base, server, protocol, url, dest, first, latest):
    repo = base / "source"
    before = snapshot(repo)
    cases = [
        ("main", {}, False, "latest", latest),
        ("HEAD", {"allowGit": "root"}, False, "latest", latest),
        ("main", {"gitShallow": True}, True, "latest", latest),
        ("HEAD", {"ignoreScripts": False, "strictAllowScripts": True}, True, "latest", latest),
        ("semver:^1", {}, False, "latest", latest),
        ("v1.0.0", {}, False, "latest", latest),
        (first, {}, True, "git", first),
        (first[:9], {}, False, "git", first),
        ("path:sub", {}, False, "latest", latest),
        (latest + "::path:sub", {}, False, "sub", latest + "::path:sub"),
        ("main", {"yes": False}, False, "cancel", None),
        ("main", {"allowGit": "none"}, False, "deny", None),
    ]
    for i, (ref, opts, packages, marker, pin) in enumerate(cases):
        raw = dest / str(i)
        a, b = [execute(npm, base, server, protocol, raw, url + "#" + ref, lean, opts, packages)
                for lean in (False, True)]
        if a != b:
            changed = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
            raise AssertionError((raw, a[:3], b[:3], changed[:20], a[4] == b[4]))
        if pin:
            installed(a, url, marker, pin)
            if not a[4]:
                raise AssertionError((raw, "missing Git reads"))
        else:
            error = json.loads(a[1])["result"]
            if marker == "cancel":
                if "canceled" not in error["message"] or not a[4]:
                    raise AssertionError((raw, error))
            elif error.get("code") != "EALLOWGIT" or a[4]:
                raise AssertionError((raw, error))
            if any("/node_modules/" in k or k.endswith(".txt") for k in a[3]):
                raise AssertionError((raw, "unexpected installation or execution"))

    # Explicit subdirectory selectors retain the commit *and* the
    # subdirectory even when npm runs the root package instead.
    a, b = [execute(npm, base, server, protocol, dest / "sub", url + "#HEAD::path:sub", lean)
            for lean in (False, True)]
    if a[:3] != b[:3] or a[4] != b[4] or a[3] == b[3]:
        raise AssertionError((dest, "unexpected explicit subdirectory results"))
    installed(a, url, "latest", latest)
    installed(b, url, "sub", latest + "::path:sub")
    if snapshot(repo) != before:
        raise AssertionError((dest, "fixture repository changed"))

    if protocol == "git":
        # Move the branch on the first fetch *after* the initial
        # advertisement and clone. Both locks say the old commit.
        def moving(lean):
            git(repo, "branch", "-f", "moving", first)
            server.requests = Move(repo)
            result = execute(npm, base, server, protocol, dest / "moving", url + "#moving", lean)
            if git(repo, "rev-parse", "moving") != latest:
                raise AssertionError("branch did not move")
            return result

        a, b = moving(False), moving(True)
        if a[:3] != b[:3] or a[4] != b[4] or a[3] == b[3]:
            raise AssertionError((dest, "unexpected branch movement results"))
        installed(a, url, "latest", first)
        installed(b, url, "git", first)
    return len(cases), 1 + int(protocol == "git")


def compare_local(npm, base, dest):
    repo = base / "source"
    first, latest = project(repo)
    before = snapshot(repo)
    url = "git+" + repo.as_uri()

    def run(ref, packages, lean, *, move=False):
        if move:
            git(repo, "branch", "-f", "moving", first)
        directory = dest / ("packages" if packages else "args") / ref
        options = {"offline": True, "yes": None if move else True}
        data = execute(npm, base, None, "file", directory, url + "#" + ref, lean, options, packages, move=move)
        if move and git(repo, "rev-parse", "moving") != latest:
            raise AssertionError((directory, "expected local branch to move during confirmation"))
        return data

    for packages in (True, False):
        for ref, marker, pin in [("HEAD", "latest", latest), ("v1.0.0", "latest", latest),
                                 ("semver:^1", "latest", latest), (first[:9], "git", first),
                                 ("path:sub", "latest", latest), (latest + "::path:sub", "sub", latest + "::path:sub")]:
            a, b = (run(ref, packages, lean) for lean in (False, True))
            if a != b:
                changed = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
                raise AssertionError((dest, packages, ref, a[:3], b[:3], changed[:10]))
            installed(a, url, marker, pin)
        a, b = (run("HEAD::path:sub", packages, lean) for lean in (False, True))
        if a[:3] != b[:3] or a[3] == b[3]:
            raise AssertionError((dest, packages, "unexpected local subdirectory results"))
        installed(a, url, "latest", latest)
        installed(b, url, "sub", latest + "::path:sub")
    if snapshot(repo) != before:
        raise AssertionError((dest, "local fixture repository changed"))

    for packages in (True, False):
        a, b = (run("moving", packages, lean, move=True) for lean in (False, True))
        if a[:3] != b[:3] or a[3] == b[3]:
            raise AssertionError((dest, packages, "unexpected local branch movement results"))
        installed(a, url, "latest", first)
        installed(b, url, "git", first)


def check_exec_git_api(npm):
    from concurrent.futures import ThreadPoolExecutor

    parent = BIN.parent / "differential"
    parent.mkdir(exist_ok=True, parents=True)
    output = Path(tempfile.mkdtemp(prefix="exec-git-", dir=parent))

    def run(protocol):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            base = Path(td)
            first, latest = project(base / "source")
            if protocol == "ssh":
                with serve_ssh(base) as server:
                    count = compare(npm, base, server, protocol, server.url, output / protocol, first, latest)
                    if server.results != [(0, b"")] * len(server.requests):
                        raise AssertionError(server.results)
                    return count
            with serve(base, protocol) as (server, _):
                url = endpoint(server, protocol) + "source"
                return compare(npm, base, server, protocol, url, output / protocol, first, latest)

    with ThreadPoolExecutor(4) as pool:
        results = list(pool.map(run, ("git", "http", "https", "ssh")))
    if [sum(values) for values in zip(*results)] != [48, 5]:
        raise AssertionError(results)
    print(f"libnpmexec Git: 48 exact pairs and 5 verified commit or subdirectory differences in {output}")
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        compare_local(npm, Path(td), output / "file")
    print("libnpmexec local Git: 12 exact pairs and 4 verified commit or subdirectory differences.")
