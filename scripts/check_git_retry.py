"""Exercise @npmcli/git retry boundaries with an isolated Git HTTP backend."""

import json
from pathlib import Path
import tempfile

from check_cli import snapshot
from check_git_remote import assert_cleanup_boundary, compare, endpoint, execute, sessions, source
from git_fixture import backend
from mock_registry import Registry, Reply


def check_git_retry(npm, env, binary, isolated_env):
    # The letters describe expected Git operations, independently of the
    # requests. A failed ls-refs or fetch restarts the whole Git process.
    operations = {"D": "discover", "L": "list", "F": "fetch"}
    view = "view --json"
    cases = [
        (view, [], 2, 503, 0, "DL DLF"),
        (view, [0], 2, 503, 0, "D DL DLF"),
        (view, [0, 1], 2, 503, 0, "D D DL DLF"),
        (view, [1], 2, 503, 0, "DL DL DLF"),
        (view, [2], 1, 503, 0, "DL D DLF"),
        (view, [3], 2, 503, 0, "DL DL DLF"),
        (view, [4], 2, 503, 0, "DL DLF DLF"),
        (view, [0], 0, 503, 128, "D"),
        (view, [0, 1], 1, 503, 128, "D D"),
        (view, [0, 1, 2], 4, 503, 128, "D D D"),
        (view, [0, 1], 0.5, 503, 128, "D D"),
        (view, [0], -1, 503, 128, "D"),
        (view, [0], 2, 404, 128, "D"),
        (view, [0], 2, 500, 128, "D"),
        ("view", [0, 1, 2], 2, 503, 128, "D D D"),
        ("view --silent", [0, 1, 2], 2, 503, 128, "D D D"),
        (view + " --fetch-retry-mintimeout=30", [], 2, 503, 1, ""),
        ("install --no-progress --json", [0], 2, 503, 0, "D DL DLF DLF DLF"),
        ("install --no-progress --json", [0, 3, 8, 13], 1, 503, 0, "D DL D DLF DL DLF DL DLF"),
        ("pack --json", [2, 6], 1, 503, 0, "DL D DLF D DLF DLF"),
    ]
    with tempfile.TemporaryDirectory(dir=npm.parent) as work:
        project = Path(work)
        repo = project / "source"
        commits = source(repo, env)
        before = snapshot(repo)
        provider = backend(project)
        counter = 0

        def route(url, method, path, headers, body):
            nonlocal counter
            index = counter
            counter += 1
            if index in failures:
                return Reply(b"temporary service failure", status, {"content-type": "text/plain"})
            return provider(url, method, path, headers, body)

        with Registry(route) as server:
            remote = endpoint(server, "http") + "source"
            for i, (action, failures, retries, status, code, plan) in enumerate(cases):
                key = f"retry-{i}"
                cmd = f"{action} --allow-git=all --ignore-scripts {remote}#main"
                options = {"npm_config_fetch_retries": str(retries),
                           "npm_config_fetch_retry_mintimeout": "5",
                           "npm_config_fetch_retry_maxtimeout": "20"}
                traffic = [("source", operations[s]) for s in plan.replace(" ", "")]

                def trial(lean, drain=False):
                    nonlocal counter
                    counter = 0
                    label = key + ("-drained" if drain else "")
                    result, requests = execute(npm, binary, isolated_env, server, None, "http",
                                               project / "fixture", label, cmd, lean, options, drain=drain)
                    actual = sessions("http", requests)
                    if result[0] != code or actual != traffic:
                        raise AssertionError((label, lean, code, result[:3], traffic, actual))
                    if action.startswith("install"):
                        files = result[3]
                        pkg = json.loads(files["project/node_modules/sample/package.json"][2])
                        for lock in ("package-lock.json", "node_modules/.package-lock.json"):
                            entry = json.loads(files["project/" + lock][2])["packages"]["node_modules/sample"]
                            if (pkg["name"], pkg["version"], entry["version"], entry["resolved"]) != (
                                    "sample", "2.0.0", "2.0.0", remote + "#" + commits[-1]):
                                raise AssertionError((label, lean, lock, pkg, entry))
                    return result, requests

                left, right = trial(False), trial(True)
                if action.startswith(("install", "pack")):
                    assert_cleanup_boundary(key, left[0], right[0])
                    left = trial(False, drain=True)
                compare(key, cmd, "http", left, right, traffic)
        if snapshot(repo) != before:
            raise AssertionError("Git retry mutated the source repository")
    print(f"Git retry: {len(cases)} command, transport and filesystem comparisons passed.", flush=True)
