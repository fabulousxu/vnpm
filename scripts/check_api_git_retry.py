"""Direct libnpmpack callers with @npmcli/git and @gar/promise-retry options."""

from pathlib import Path
import subprocess
import sys
import tempfile

from check_api_pack_git import execute, same
from check_api_pack_local import inspect
from check_cli import snapshot
from check_git_remote import endpoint, sessions
from check_git_source import source
from git_fixture import backend
from mock_registry import Registry, Reply
from reference import BIN, ROOT, isolated_env


def cases():
    def settings(retries, **more):
        return {"retry": {"retries": retries, "minTimeout": 2, "maxTimeout": 10, **more}}

    top = {"retry": None, "fetchRetryMintimeout": 2, "fetchRetryMaxtimeout": 10}
    success = "DL DLF DLF"
    yield [], settings(2), 503, success, None
    yield [0], settings(1), 503, "D " + success, None
    yield [1], settings(1), 503, "DL " + success, None
    yield [0, 1], settings(2), 503, "D D " + success, None
    yield [0], settings(0), 503, "D", "GitConnectionError"
    yield [0, 1], settings(1), 503, "D D", "GitConnectionError"
    yield [0, 1, 2], settings(9), 503, "D D D", "GitConnectionError"
    yield [0, 1], settings(0.25), 503, "D D", "GitConnectionError"
    yield [0], settings(-1), 503, "D", "GitConnectionError"
    yield [0], settings(3, maxRetryTime=-1), 503, "D", "GitConnectionError"
    yield [0], settings(1, maxRetryTime=0), 503, "D " + success, None
    yield [0, 1], settings(1, forever=True), 503, "D D " + success, None
    yield [0, 1, 2], settings(0, forever=True), 503, "D D D", "GitConnectionError"
    yield [0], {"retry": []}, 503, "D", "GitConnectionError"
    yield [0, 1], {"retry": [3]}, 503, "D D", "GitConnectionError"
    yield [0, 1], {"retry": [5, 1, 3]}, 503, "D D " + success, None
    yield [0, 1], dict(top, fetchRetries=0), 503, "D D " + success, None
    yield [0, 1], dict(top, fetchRetries=1), 503, "D D", "GitConnectionError"
    yield [0], settings(2), 404, "D", "GitUnknownError"
    yield [0], settings(2), 500, "D", "GitUnknownError"
    yield [], settings(2, minTimeout=11), 503, "", "Error"


def check_trace(data, expected, failure, ids, options):
    result, _, _, requests = data
    phases = {"D": "discover", "L": "list", "F": "fetch"}
    wanted = [("source", phases[c]) for c in expected if c != " "]
    if sessions("http", requests) != wanted:
        raise AssertionError((expected, sessions("http", requests)))
    if failure is None:
        inspect(data, ids, options)
        return
    error = result["error"]
    if error["type"] != failure:
        raise AssertionError(error)
    if failure == "Error":
        if error["message"] != "minTimeout is greater than maxTimeout" or error["keys"]:
            raise AssertionError(error)
    elif error["own"]["code"] != 128 or error["own"]["signal"] is not None:
        raise AssertionError(error)


def clone_boundary(a, b, label, failure):
    # npm reports a worktree with a random suffix. The Lean reader
    # reports the actual bare repository. Keep both complete traces.
    if a[2:] != b[2:] or (failure is None and a[0] != b[0]):
        raise AssertionError((label, "clone result, files or traffic"))
    if a[1][1:] != b[1][1:]:
        raise AssertionError((label, a[1], b[1]))
    for data, target in [(a, "git-clone"), (b, "clone --bare")]:
        level, tool, message = data[1][0]
        if ((level, tool) != ("silly", "git") or target not in message
                or not message.endswith(" attempt # 2")):
            raise AssertionError((label, message))
        if failure:
            own = data[0]["error"]["own"]
            if target not in " ".join(own["args"]) or "503" not in own["stderr"]:
                raise AssertionError((label, own))


def run(npm, dest):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)
        repo = root / "source"
        ids = source(repo, isolated_env(root))
        before = snapshot(repo)
        provider = backend(root)
        state = {}

        def route(url, method, path, headers, body):
            index = state["index"]
            state["index"] += 1
            if index in state["failures"]:
                return Reply(b"temporary service failure", state["code"], {"content-type": "text/plain"})
            return provider(url, method, path, headers, body)

        with Registry(route) as server:
            spec = endpoint(server, "http") + "source#main"

            def compare(label, failures, options, code, trace, error, clone=False):
                results = []
                for original in [True, False]:
                    state.update(index=0, failures=failures, code=code)
                    data = execute(npm, root, dest / label, spec, options, original, server, None, "http")
                    check_trace(data, trace, error, ids, options)
                    results.append(data)
                if clone:
                    clone_boundary(*results, label, error)
                else:
                    same(label, *results)

            for i, case in enumerate(cases()):
                compare(f"refs-{i}", *case)
            retry = {"retry": [2]}
            compare("clone", [2], retry, 503, "DL D DLF DLF", None, True)
            compare("fetch", [4], retry, 503, "DL DLF DLF DLF", None, True)
            compare("follow", [5, 6], retry, 503, "DL DLF D D", "GitConnectionError", True)
        if before != snapshot(repo):
            raise AssertionError("Git retry changed the source")


def check_git_retry_api(npm):
    parent = BIN.parent / "differential"
    parent.mkdir(parents=True, exist_ok=True)
    dest = Path(tempfile.mkdtemp(prefix="git-retry-api-", dir=parent))
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        subprocess.run(["bash", ROOT / "scripts/loopback.sh", sys.executable, Path(__file__).resolve(),
                        npm, dest], check=True, timeout=180, env=isolated_env(Path(td)))
    print(f"Git library retries: {len(list(cases()))} comparisons match, "
          f"3 clone diagnostics checked separately. Raw traces in {dest}.")


if __name__ == "__main__":
    run(Path(sys.argv[1]), Path(sys.argv[2]))
