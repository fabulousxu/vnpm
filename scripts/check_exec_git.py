"""Run a pinned exec archive entirely inside the existing private HTTPS fixture."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

from check_cli import snapshot
from check_exec_sources import check_marker, program
from check_git_hosted import PROJECTS, private, sequence, service
from check_git_remote import execute
from git_fixture import git_env
from private_https import isolate
from reference import isolated_env


def exec_source(repo):
    repo.mkdir()
    env = {**git_env(), "GIT_AUTHOR_DATE": "2024-03-26T10:01:02+0000",
           "GIT_COMMITTER_DATE": "2024-03-26T10:01:02+0000"}

    def git(*args):
        return subprocess.check_output(["/usr/bin/git", "-c", "user.name=Test", "-c",
                                        "user.email=test@localhost", *args],
                                       cwd=repo, env=env, stderr=subprocess.PIPE, timeout=10).decode().strip()

    git("init", "-b", "main")
    pkg = {"name": "exec-test", "version": "1.0.0", "main": "index.js", "license": "MIT", "bin": "index.js"}
    (repo / "package.json").write_text(json.dumps(pkg))
    (repo / "index.js").write_text(program("git"))
    git("add", "package.json", "index.js")
    git("commit", "-m", "Local exec fixture")
    return git("rev-parse", "HEAD")


def worker(npm, binary):
    isolate([*PROJECTS, "codeload.github.com"], "VNPM_EXEC_FD")
    listener = socket.socket(fileno=int(os.environ.pop("VNPM_EXEC_FD")))
    listener.set_inheritable(False)
    if listener.getsockname() != ("127.0.0.1", 443):
        raise AssertionError("unexpected HTTPS listener")
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base = Path(td)
        sha = exec_source(base / "source")
        before = snapshot(base / "source")
        command = "exec --yes --allow-git=all -- gh/alpha#" + sha
        with service(base, listener, [sha], ["ok"]) as (server, cert):
            responder = server.route
            # The upstream mock expects two downloads. Exercise a first uncached
            # response followed by a reusable one, plus always and never cacheable.
            for label, schedule in [
                ("first-miss", ["no-store", "public, max-age=300"]),
                ("fresh", ["public, max-age=300"]),
                ("uncached", ["no-store"] * 4),
            ]:
                def run(lean):
                    pending = list(schedule)

                    def reply(*args):
                        result = responder(*args)
                        if not pending:
                            raise AssertionError(("excess Git downloads", label))
                        result.headers["cache-control"] = pending.pop(0)
                        return result

                    server.route = reply
                    result, requests = execute(npm, binary, isolated_env, server, cert, "https",
                                               base / "fixture", "exec-pinned-" + label, command, lean,
                                               protect=private)
                    if pending or sequence("github.com", sha, requests) != ["tar"] * len(schedule):
                        raise AssertionError(("pinned exec downloads", label, requests))
                    check_marker(result, "", "git")
                    return result, requests

                a, left = run(False)
                b, right = run(True)
                if a != b or left != right:
                    changed = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
                    raise AssertionError(("pinned Git exec", label, a[:3], b[:3], changed, left, right))
        if snapshot(base / "source") != before:
            raise AssertionError("unexpected change to the synthetic repository")


def check_exec_git(npm, binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        subprocess.run([sys.executable, Path(__file__).resolve(), npm.resolve(), binary.resolve()],
                       cwd=npm, env=isolated_env(Path(td)), check=True, timeout=180)
    print("Pinned Git exec: 3 isolated CLI checks match, including archive requests and bin execution.")


def check_exec_pins(npm, binary):
    """Pin one inspected object across the public exec and npx entry points."""
    from concurrent.futures import ThreadPoolExecutor
    from contextlib import contextmanager
    import shlex
    from check_api_exec_git import Move, git, project
    from check_git_remote import endpoint
    from check_git_ssh import serve as serve_ssh, transport
    from git_fixture import serve

    @contextmanager
    def services(base, protocol):
        if protocol == "file":
            yield None, None, "git+" + (base / "source").as_uri()
        elif protocol == "ssh":
            with serve_ssh(base) as server:
                yield server, None, server.url
        else:
            with serve(base, protocol) as (server, cert):
                yield server, cert, endpoint(server, protocol) + "source"

    def check(result, url, marker, suffix):
        check_marker(result, "", marker, b'[6,"first","","two words","a\'b"]')
        files = result[3]
        slots = [k.removesuffix("package-lock.json") for k in files if k.endswith("/package-lock.json")]
        if len(slots) != 1 or not slots[0].startswith("cache/_npx/"):
            raise AssertionError(("expected one cache entry", slots))
        for path in ("package-lock.json", "node_modules/.package-lock.json"):
            record = json.loads(files[slots[0] + path][2])["packages"]["node_modules/exec-test"]
            if record["resolved"] != url + "#" + suffix:
                raise AssertionError((marker, path, record))
        executable = files[slots[0] + "node_modules/exec-test/index.js"]
        if executable[1] != 0o755 or f"exec-{marker}.txt".encode() not in executable[2]:
            raise AssertionError((marker, executable))

    def run(protocol):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            base = Path(td)
            repo = base / "source"
            first, latest = project(repo)
            before = snapshot(repo)
            exact = differences = 0
            with services(base, protocol) as (server, cert, url):
                def pair(entry, ref, flags="--yes --allow-git=all"):
                    program, cmd = (binary, "exec ") if entry == "npm-cli.js" else (npm / "bin/vnpx", "")
                    line = cmd + flags + " --ignore-scripts -- " + shlex.join(
                        [url + "#" + ref, "first", "", "two words", "a'b"])
                    key = f"exec-pin-{protocol}-{entry}-{ref}"
                    def call(lean):
                        env, files = {}, {}
                        if protocol == "ssh":
                            env = transport(server, lean)
                            files["home/.ssh/known_hosts"] = server.known_hosts()
                        if ref == "moving":
                            git(repo, "branch", "-f", "moving", first)
                            server.requests = Move(repo)
                        return execute(npm, program, isolated_env, server, cert, protocol, base / "work",
                                       key, line, lean, env, files, entry=entry)
                    (a, left), (b, right) = call(False), call(True)
                    if a[:3] != b[:3] or left != right:
                        raise AssertionError((key, a[:3], b[:3], len(left), len(right), left == right))
                    return a, b, left

                for entry in ["npm-cli.js", "npx-cli.js"]:
                    for ref, marker, pin in [("main", "latest", latest), ("semver:^1", "latest", latest),
                                             (first[:9], "git", first), ("path:sub", "latest", latest),
                                             (latest + "::path:sub", "sub", latest + "::path:sub")]:
                        a, b, requests = pair(entry, ref)
                        if a != b or protocol != "file" and not requests:
                            changed = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
                            raise AssertionError((entry, protocol, ref, changed[:10]))
                        check(a, url, marker, pin)
                        exact += 1
                    a, b, requests = pair(entry, "HEAD", "--yes --allow-git=none")
                    if a != b or not a[0] or b"EALLOWGIT" not in a[2] or requests:
                        raise AssertionError((entry, protocol, "allow-git=none", a[:3], b[:3], requests))
                    exact += 1

                    a, b, _ = pair(entry, "HEAD::path:sub")
                    check(a, url, "latest", latest)
                    check(b, url, "sub", latest + "::path:sub")
                    differences += 1
                if snapshot(repo) != before:
                    raise AssertionError((protocol, "changed source"))
                if protocol == "ssh" and server.results != [(0, b"")] * len(server.requests):
                    raise AssertionError(server.results)
                if protocol == "git":
                    for entry in ["npm-cli.js", "npx-cli.js"]:
                        a, b, _ = pair(entry, "moving")
                        check(a, url, "latest", first)
                        check(b, url, "git", first)
                        if git(repo, "rev-parse", "moving") != latest:
                            raise AssertionError("expected branch to move")
                        differences += 1
            return exact, differences

    with ThreadPoolExecutor(5) as pool:
        results = list(pool.map(run, ("file", "git", "http", "https", "ssh")))
    totals = [sum(col) for col in zip(*results)]
    if totals != [60, 12]:
        raise AssertionError(totals)
    print("Git exec and npx: 60 exact pairs and 12 verified subdirectory or branch differences.")


if __name__ == "__main__":
    worker(Path(sys.argv[1]), Path(sys.argv[2]))
