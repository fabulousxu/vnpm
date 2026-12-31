"""Compare CLI output, archives, installed trees and Git upload-pack traffic on loopback."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_fetch import normalize_cache
from check_git_source import assert_cleanup_boundary, source
from git_fixture import serve
from reference import BIN, reference_command
from test_ports import guard


def endpoint(server, protocol):
    return ("" if protocol == "git" else "git+") + server.url


@contextmanager
def source_service(base, protocol):
    if protocol == "file":
        yield None, None, "git+" + (base / "source").as_uri()
    elif protocol == "ssh":
        from check_git_ssh import serve as serve_ssh
        with serve_ssh(base) as server:
            yield server, None, server.url
    else:
        with serve(base, protocol) as (server, cert):
            yield server, cert, endpoint(server, protocol) + "source"


def execute(npm, binary, isolated_env, server, cert, protocol, root, key, command, lean, extra=None, files=None, drain=False,
            *, protect=guard, entry="npm-cli.js"):
    args = shlex.split(command)
    env = {"GIT_ALLOW_PROTOCOL": protocol, "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0",
           "npm_config_offline": "false", "npm_config_fetch_retries": "0", "npm_config_audit": "false",
           "npm_config_fund": "false"}
    if cert:
        env.update(npm_config_cafile=str(cert), GIT_SSL_CAINFO=str(cert))
    case = Case(args, env={**env, **(extra or {})},
                files={"project/package.json": '{"name":"here","version":"1.2.3"}', **(files or {})})
    ports = [] if server is None else [(server if protocol == "git" else server.server).server_port]
    label = "vnpm" if lean else "npm"
    program = [binary] if lean else reference_command(npm, args, entry=entry)
    if drain and not lean:
        program[1:1] = ["--require", Path(__file__).with_name("git_drain.cjs").resolve()]
    root.mkdir()
    cwd, env = fixture(case, root, isolated_env)
    offset = 0 if server is None else len(server.requests)
    start = time.time_ns() // 1_000_000
    proc = subprocess.run(protect(ports, [*program, *args]), cwd=cwd, env=env, capture_output=True, timeout=40)
    end = time.time_ns() // 1_000_000
    tree = snapshot(root)
    raw = BIN.parent / "git-source-raw" / f"{key}-{label}"
    raw.mkdir(exist_ok=True, parents=True)
    if protocol == "ssh":
        server.wait()
    requests = [] if server is None else server.requests[offset:]
    (raw / "requests").write_text(repr(requests))
    if any("index-v5/" in k for k in tree):
        tree = normalize_cache(tree, raw, start, end, pacote=True)
    shutil.rmtree(root)
    return (proc.returncode, proc.stdout, proc.stderr, tree), requests


def sessions(protocol, traffic):
    if protocol == "git":
        return [cmd.removeprefix("git-upload-pack /") for cmd, _ in traffic]
    targets = []
    for method, path, headers, body in traffic:
        repo = path.split("/")[1]
        if method == "GET" and not body:
            targets.append((repo, "discover"))
        elif method == "POST" and body.startswith(b"0014command=ls-refs\n"):
            targets.append((repo, "list"))
        elif method == "POST" and body.startswith(b"0011command=fetch"):
            targets.append((repo, "fetch"))
        else:
            raise AssertionError((method, path, headers, body[:100]))
    return targets


def plan(protocol, repos, lookup=True):
    out = []
    if lookup:
        out.extend(["source"] if protocol == "git" else [("source", "discover"), ("source", "list")])
    for repo in repos:
        out.extend([repo] if protocol == "git" else [(repo, s) for s in ("discover", "list", "fetch")])
    return out


def cases(url, commits):
    for ref in ["", "#main", "#HEAD~1", "#stable", "#v1.0.0", "#refs/tags/v1.2.0", "#semver:^1",
                "#semver:%3E%3D2", "#path:sub", "#v1.0.0::path:sub", "#" + commits[0],
                "#" + commits[1][:9], "#absent", "#semver:^7"]:
        yield f"view --ignore-scripts --allow-git=all {url}{ref} --json"
    for cmd in ["view", "cache add", "install --no-progress", "pack", "pack --dry-run"]:
        for policy in ["none", "root", "all"]:
            for ref in ["", "#v1.0.0", "#semver:^1", "#absent"]:
                yield f"{cmd} --ignore-scripts --allow-git={policy} {url}{ref} --json"
    for cmd in ["view", "install --no-progress", "pack"]:
        for ref in ["#path:sub", "#" + commits[0], "#semver:^7"]:
            yield f"{cmd} --ignore-scripts --allow-git=all {url}{ref} --json"


def expected(cmd, protocol):
    if "--allow-git=none" in cmd:
        return []
    count = 1
    if "#semver:^7" in cmd:
        count = 0
    elif "#absent" not in cmd:
        if cmd.startswith("install"):
            count = 3
        elif cmd.startswith("pack"):
            count = 2 if "--allow-git=root" in cmd else 3
    return plan(protocol, ["source"] * count)


def compare(key, cmd, protocol, left, right, traffic):
    a, l = left
    b, r = right
    for requests in (l, r):
        if sessions(protocol, requests) != traffic:
            raise AssertionError((key, cmd, traffic, sessions(protocol, requests)))
    if a != b:
        changes = [k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)]
        raise AssertionError((key, cmd, a[:3], b[:3], changes[:10]))
    return 0


def check_git_remote(npm, env, binary, isolated_env):
    groups = 6

    def check(item):
        protocol, group = item
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            base = Path(tmp)
            root = base / "fixture"
            repo = base / "source"
            commits = source(repo, env)
            before = snapshot(repo)
            results = []
            with serve(base, protocol) as (server, cert):
                url = endpoint(server, protocol) + "source"
                for i, cmd in enumerate(cases(url, commits)):
                    if i % groups != group:
                        continue
                    key = f"remote-{protocol}-{i}"
                    a, b = [execute(npm, binary, isolated_env, server, cert, protocol, root, key, cmd, lean)
                            for lean in (False, True)]
                    traffic = expected(cmd, protocol)
                    count = 0
                    if cmd.startswith(("pack ", "install ")) and a[0][0] == 0:
                        count = assert_cleanup_boundary(key, a[0], b[0])
                        if sessions(protocol, a[1]) != traffic:
                            raise AssertionError((key, traffic, sessions(protocol, a[1])))
                        # Also require an exact full-tree match after allowing the reference
                        # event loop to drain, even when there were no CLI leftovers.
                        a = execute(npm, binary, isolated_env, server, cert, protocol, root, key + "-drained",
                                    cmd, False, drain=True)
                    compare(key, cmd, protocol, a, b, traffic)
                    results.append(count)
                if not group:
                    safeguards(npm, binary, isolated_env, server, cert, protocol, root)
            if snapshot(repo) != before:
                raise AssertionError("source worktree or Git objects changed")
            return results

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        values = [v for row in pool.map(check, [(p, i) for p in ("git", "http", "https")
                                                 for i in range(groups)]) for v in row]
    residue = [v for v in values if v]
    print(f"Remote Git: {len(values)-len(residue)} CLI matches with upload-pack phases. "
          f"Separate upstream temporary file counts: {residue}")


def safeguards(npm, binary, isolated_env, server, cert, protocol, root):
    url = endpoint(server, protocol) + "source"
    prefix = "view --allow-git=all --ignore-scripts --json "
    marker = "untrusted-test-only"
    count = 0

    def run(cmd, lean=True, opts=None):
        nonlocal count
        count += 1
        key = f"remote-guard-{protocol}-{count}"
        return execute(npm, binary, isolated_env, server, cert, protocol, root, key, cmd, lean, opts)

    def refused(cmd, code, opts=None, hits=0):
        result, requests = run(cmd, opts=opts)
        if (result[0] != 1 or code not in result[2] or len(requests) != hits or
                any(k.startswith("tmp/") for k in result[3])):
            raise AssertionError((cmd, result[:3], len(requests)))
        return requests

    # npm's Git transport still contacts the repository in offline mode.
    offline = prefix + "--offline " + url
    js, requests = run(offline, False)
    if js[0] or sessions(protocol, requests) != plan(protocol, ["source"]):
        raise AssertionError(("upstream offline", js[:3], len(requests)))
    refused(offline, b"ENOTCACHED")
    refused(prefix + url + "#path:../bad", b"EGIT")
    refused(prefix + url.replace("://", f"://u:{marker}@"), b"ENOTSUP")
    refused(prefix + url + "?download=1", b"ENOTSUP")
    refused(prefix + url + "%00", b"ENOTSUP")
    # Changing the user's Git settings must not redirect an otherwise valid source.
    opts = {"GIT_CONFIG_COUNT": "2", "GIT_CONFIG_KEY_0": "url.file:///not-a-repo.insteadOf",
            "GIT_CONFIG_VALUE_0": server.url, "GIT_CONFIG_KEY_1": "http.extraHeader",
            "GIT_CONFIG_VALUE_1": "X-Test: " + marker}
    lean, requests = run(prefix + url, opts=opts)
    if lean != js or marker in repr(requests) or sessions(protocol, requests) != plan(protocol, ["source"]):
        raise AssertionError(("unexpected Git environment", lean[:3], len(requests)))
    if protocol != "git":
        redirect = endpoint(server, protocol) + "redirect/source"
        requests = refused(prefix + redirect, b"EGIT", hits=1)
        if requests[0][1] != "/redirect/source/info/refs?service=git-upload-pack":
            raise AssertionError("Git redirect")
    if cert:
        refused(prefix + url, b"EGIT", {"npm_config_cafile": None, "npm_config_strict_ssl": "false"})
    print(f"Remote Git ({protocol}): {count} separate network, policy and environment controls passed.")
