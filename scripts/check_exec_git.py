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


if __name__ == "__main__":
    worker(Path(sys.argv[1]), Path(sys.argv[2]))
