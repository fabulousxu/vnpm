"""Hosted Git API reads in private HTTPS namespaces, including git-upload-pack."""

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

from check_api_pack_git import execute, payload, same, SUB
from check_cli import snapshot, worker_count
from check_git_hosted import PROJECTS, SPECS, sequence, service
from check_git_remote import plan
from check_git_source import source
from private_https import isolate
from reference import BIN, isolated_env

VERSIONS = ("1.0.0", "1.2.0", "2.0.0")
DEEP = {"gitShallow": False, "dryRun": False}
SHALLOW = {"gitShallow": True, "dryRun": False}
STORE = {"cache": True, "dryRun": False}


def samples():
    for name, host in SPECS:
        for ref, release in [("#main", 2), ("#v1.2.0", 1)]:
            for opts in [{"dryRun": False}, DEEP]:
                yield name, host, ref, release, opts
        for ref, release, opts in [("", 2, {}), ("#semver:^1", 1, STORE),
                                   ("#stable", 1, SHALLOW), ("#HEAD~1", 1, {})]:
            yield name, host, ref, release, opts
        if name.startswith("https://git.sr.ht/"):
            for opts in [{"dryRun": False}, DEEP, SHALLOW]:
                yield name, host, "#SHA", 1, opts


def check_depth(item, requests, sha):
    name, host, ref, _, opts = item
    plain = name.startswith("https://git.sr.ht/")
    pinned = ref == "#SHA"
    seq = sequence(host, sha, requests)
    expected = plan("https", ["source"])
    if plain:
        expected = (["tar"] + expected if pinned else expected +
                    plan("https", ["source"], lookup=False))
    else:
        expected += ["tar"]
    if seq != expected:
        raise AssertionError((item, seq, expected))
    shallow = opts.get("gitShallow", host != "git.sr.ht")
    expected_depths = [shallow and ref != "#HEAD~1"]
    if plain and not pinned:
        expected_depths.append(shallow)
    depths = [b"000cdeepen 1" in body for _, _, _, body in requests if body.startswith(b"0011command=fetch")]
    if depths != expected_depths:
        raise AssertionError((item, depths, expected_depths))


def discovery(call, ids, policy, dest, index, groups):
    count = 0
    for i, item in enumerate(samples()):
        if i % groups != index:
            continue
        name, host, ref, release, opts = item
        sha = ids[release]
        spec = name + ref.replace("#SHA", "#" + sha)
        folder = dest / str(i)
        a, b = (call(folder, spec, opts, original) for original in (True, False))
        same(folder, a, b)
        check_depth(item, b[3], sha)
        payload(b, opts.get("dryRun") is False, VERSIONS[release])
        if b[0]["ok"]["resolved"].split("#")[-1] != sha:
            raise AssertionError((item, b[0]["ok"]["resolved"]))
        count += 1
    return count


def failure_cases():
    for name, host in SPECS:
        plain = name.startswith("https://git.sr.ht/")
        for opts in ({"dryRun": False}, STORE):
            yield name, host, "#SHA", 1, opts, [404] if plain else [404, 404]
        if not plain:
            for ref, release in [("#main", 2), ("#v1.2.0", 1)]:
                yield name, host, ref, release, {"dryRun": False}, [404]
    for name, host in SPECS[:7]:
        for statuses in [[404, 200], [200, 404], [401, 410], [403, 500], [503, 404]]:
            yield name, host, "#SHA", 1, STORE, statuses


def recovery_steps(name, ref, statuses):
    seen = ref != "#SHA"
    traffic = plan("https", ["source"]) if seen else []
    for status in statuses:
        traffic.append("tar")
        if status != 200:
            traffic.extend(plan("https", ["source"], lookup=not seen))
            seen = True
    if name.startswith("https://git.sr.ht/"):
        traffic.extend(plan("https", ["source"], lookup=not seen))
    return traffic


def recovery(call, ids, policy, dest, index, groups):
    count = 0
    for i, item in enumerate(failure_cases()):
        if i % groups != index:
            continue
        name, host, ref, release, opts, statuses = item
        sha = ids[release]
        spec = name + ref.replace("#SHA", "#" + sha)
        folder = dest / str(i)
        results = []
        for original in [True, False]:
            policy[:] = ["sequence", list(statuses)]
            results.append(call(folder, spec, opts, original))
            if policy[1]:
                raise AssertionError((folder, "unconsumed replies", policy, results[-1][0]))
        a, b = results
        same(folder, a, b)
        payload(b, True, VERSIONS[release])
        if sequence(host, sha, b[3]) != recovery_steps(name, ref, statuses):
            raise AssertionError((folder, item, b[3]))
        if b[0]["ok"]["resolved"].split("#")[-1] != sha:
            raise AssertionError((item, b[0]["ok"]["resolved"]))
        count += 1
    return count


def run(npm, index, groups, suite):
    isolate([*PROJECTS, "codeload.github.com"], "VNPM_GIT_FD")
    listener = socket.socket(fileno=int(os.environ.pop("VNPM_GIT_FD")))
    listener.set_inheritable(False)
    if listener.getsockname() != ("127.0.0.1", 443):
        raise AssertionError("unexpected hosted Git listener")
    parent = BIN.parent / "differential"
    parent.mkdir(parents=True, exist_ok=True)
    dest = Path(tempfile.mkdtemp(dir=parent, prefix="git-api-" + suite + "-"))
    print(dest, flush=True)
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)
        repo = root / "source"
        commits = source(repo, isolated_env(root))
        prior = snapshot(repo)
        policy = ["ok", 0]
        with service(root, listener, commits, policy, archive_suffixes=("", SUB)) as (server, cert):
            def call(folder, spec, opts, original):
                return execute(npm, root, folder, spec, {"cafile": str(cert), **opts}, original,
                               server, cert, "https")
            count = {"depth": discovery, "recovery": recovery}[suite](call, commits, policy, dest, index, groups)
        if prior != snapshot(repo):
            raise AssertionError("modified Git fixture")
        print(count)


def check(npm, suite, expected):
    groups = min(6, worker_count())

    def worker(index):
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            stdout = subprocess.check_output([sys.executable, Path(__file__).resolve(), npm, str(index),
                                              str(groups), suite], env=isolated_env(Path(td)), timeout=300)
            dest, count = stdout.decode().splitlines()
            return dest, int(count)

    with ThreadPoolExecutor(groups) as pool:
        results = list(pool.map(worker, range(groups)))
    if sum(n for _, n in results) != expected:
        raise AssertionError(results)


def check_git_discovery(npm):
    check(npm, "depth", 147)
    print("Hosted Git API: 147 branch, tag, range, revision and literal cases, including exact clone depth.")


def check_git_recovery(npm):
    check(npm, "recovery", 105)
    print("Hosted Git HTTP fallback: 105 exact archive/clone sequences, with first and second failures.")


if __name__ == "__main__":
    run(Path(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
