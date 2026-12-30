"""Compare Git library upload-pack traffic using only private loopback."""

import base64
from concurrent.futures import ThreadPoolExecutor
from itertools import product
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from check_api_pack_git import execute, payload, same
from check_api_pack_local import VERSIONS, WRITE, inspect
from check_cli import snapshot
from check_git_remote import endpoint, sessions, plan
from check_git_source import source
from git_fixture import serve
from reference import BIN, ROOT, isolated_env

PROTOCOLS = ("git", "http", "https")


def cases(ids):
    for suffix in ["", "#HEAD", "#main", "#HEAD~1", "#latest", "#refs/heads/latest", "#stable",
                   "#v1.0.0", "#refs/tags/v1.2.0", "#semver:^1", "#semver:1.0.0", "#semver:*",
                   "#semver:%3E%3D2", "#" + ids[0][:9], "#" + ids[1] + "::path:sub",
                   *("#" + commit for commit in ids)]:
        yield suffix, {}, 2, None
        yield suffix, WRITE, 2, None
    for opts in ({}, WRITE):
        yield "#bad", opts, 1, 1
        yield "#semver:6", opts, 0, "ETARGET"
        yield "", dict(opts, allowGit="root"), 1, "EALLOWGIT"
        yield "", dict(opts, allowGit="none"), -1, "EALLOWGIT"


def trace(protocol, data, clones):
    traffic = data[3]
    if protocol == "ssh":
        if traffic != ["git-upload-pack '/source'"] * (clones + 1):
            raise AssertionError((traffic, clones))
        return
    expected = [] if clones < 0 else plan(protocol, ["source"] * clones)
    actual = sessions(protocol, traffic)
    if actual != expected:
        raise AssertionError((actual, expected))


def exact(call, protocol, ids):
    count = 0
    for suffix, opts, clones, error in cases(ids):
        label = f"direct-{count}"
        a, b = (call(label, suffix, opts, original) for original in (True, False))
        # This includes raw discovery flags, upload-pack bodies and
        # request headers for HTTP(S), and the command and attributes
        # of each Git daemon connection.
        same(label, a, b)
        trace(protocol, b, clones)
        if error is None:
            inspect(b, ids, opts)
        elif b[0]["error"]["own"]["code"] != error:
            raise AssertionError((label, b[0]))
        count += 1
    return count


def controls(call, base, protocol, ids):
    for i, opts in enumerate([{}, WRITE]):
        label = f"inner-{i}"
        a, b = (call(label, "#path:sub", opts, original) for original in (True, False))
        top = call(label + "-root", "#" + ids[2], opts, True)
        inner = call(label + "-inner", "#" + ids[2] + "::path:sub", opts, True)
        inspect(top, ids, opts)
        inspect(inner, ids, opts)
        files = dict(top[2])
        if i:
            files["project/out/inner-2.0.0.tgz"] = files.pop("project/out/sample-2.0.0.tgz")
        same(label, a, (top[0], top[1], files, top[3]))
        same(label, b, inner)
        trace(protocol, a, 2)
        trace(protocol, b, 2)

        label = f"offline-{i}"
        c, d = (call(label, "", dict(opts, offline=True), original) for original in (True, False))
        inspect(c, ids, opts)
        same(label, c, top)
        if (d[0]["error"]["own"]["code"] != "ENOTCACHED" or d[3] or d[1] or
                any(p.startswith("project/out/") or "/content-v2/" in p for p in d[2])):
            raise AssertionError((label, d))
    marker = "git-sentinel"
    bad = [base + "#path:../bad", base.replace("://", f"://u:{marker}@"), base + "?download=1",
           base + "%00"]
    for i, spec in enumerate(bad):
        r = call(f"unsafe-{i}", "", WRITE, False, url=spec)
        if (r[0]["error"]["own"]["code"] != "EGIT" or r[3] or marker in repr(r[:2])
                or any(p.startswith("project/out/") for p in r[2])):
            raise AssertionError((i, r))
    if protocol != "git":
        r = call("redirect", "", WRITE, False, url=base.removesuffix("source") + "redirect/source")
        if (r[0]["error"]["own"]["code"] != "EGIT" or len(r[3]) != 1 or
                r[3][0][1] != "/redirect/source/info/refs?service=git-upload-pack"):
            raise AssertionError(r)
    if protocol == "https":
        for i, ca in enumerate(["", "no-such-file"]):
            r = call(f"untrusted-{i}", "", dict(WRITE, cafile=ca, strictSSL=False), False)
            if r[0]["error"]["own"]["code"] != "EGIT" or r[3]:
                raise AssertionError(r)
    secrets = {"token": marker, "otp": marker, "headers": {"authorization": marker}, "git": "missing"}
    r = call("credentials", "", dict(WRITE, **secrets), False)
    same("ignored caller Git and credentials", r, top)


def moved(call, protocol, server, repo, ids, env):
    # Move the branch exactly once between reading the manifest and the
    # second clone, keeping all tagged objects present. Each run starts
    # from an identical fresh copy of the synthetic source.
    clean = repo.parent / "pristine"
    repo.rename(clean)

    def restore():
        if repo.exists():
            shutil.rmtree(repo)
        shutil.copytree(clean, repo, symlinks=True)
        if snapshot(clean) != snapshot(repo):
            raise AssertionError("initial source differs")

    for ref, old, new in [("main", 2, 0), ("latest", 1, 2)]:
        label = "move-" + ref
        restore()
        normal = call(label + "-expected", "#" + ids[old], {"dryRun": False}, True)
        changed = call(label + "-changed", "#" + ids[new], {"dryRun": False}, True)
        captured = []

        class Switch(list):
            def append(self, item):
                super().append(item)
                if len(self) == (3 if protocol == "git" else 6):
                    subprocess.run(["/usr/bin/git", "update-ref", "refs/heads/" + ref, ids[new], ids[old]],
                                   cwd=repo, env=env, check=True, capture_output=True, timeout=10)
                    captured.append(ref)

        rows = []
        for original in [True, False]:
            restore()
            server.requests = Switch()
            rows.append(call(label, "#" + ref, {"dryRun": False}, original))
            server.requests = []
        a, b = rows
        for row in rows:
            trace(protocol, row, 2)
        if captured != [ref, ref] or a[3] != b[3]:
            raise AssertionError((label, captured, a[3], b[3]))
        payload(a, True, VERSIONS[old], contents=VERSIONS[new])
        payload(b, True, VERSIONS[old])
        altered = dict(normal[0]["ok"])
        for k in ("bytes", "integrity"):
            altered[k] = changed[0]["ok"][k]
        files = dict(normal[2])
        files[f"project/out/sample-{VERSIONS[old]}.tgz"] = (
            "file", 0o644, base64.b64decode(altered["bytes"], validate=True))
        same(label, a, ({"ok": altered}, normal[1], files, a[3]))
        same(label, b, (*normal[:3], a[3]))
    restore()


def shard(npm, dest, protocol, special):
    directory = dest / protocol / ("guards" if special else "pairs")
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)
        env = isolated_env(root)
        repo = root / "source"
        ids = source(repo, env)
        prior = snapshot(repo)
        with serve(root, protocol) as (server, cert):
            base = endpoint(server, protocol) + "source"

            def call(label, suffix, opts, original, *, url=base):
                options = {"cafile": str(cert), **opts} if cert else opts
                return execute(npm, root, directory / label, url + suffix, options, original,
                               server, cert, protocol)

            if special:
                controls(call, base, protocol, ids)
                if prior != snapshot(repo):
                    raise AssertionError("unexpected repository write")
                moved(call, protocol, server, repo, ids, env)
                count = 0
            else:
                count = exact(call, protocol, ids)
        if prior != snapshot(repo):
            raise AssertionError("unexpected changes to source")
        return count


def network(npm):
    parent = BIN.parent / "differential"
    parent.mkdir(parents=True, exist_ok=True)
    dest = Path(tempfile.mkdtemp(prefix="git-net-api-", dir=parent))
    print(dest, flush=True)
    with ThreadPoolExecutor(6) as pool:
        results = list(pool.map(lambda args: shard(npm, dest, *args), product(PROTOCOLS, [False, True])))
    if results != [44, 0] * 3:
        raise AssertionError(results)
    print(sum(results))


def check_git_network_api(npm):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        proc = subprocess.check_output(["bash", ROOT / "scripts/loopback.sh", sys.executable,
                                        Path(__file__).resolve(), npm], timeout=300, env=isolated_env(Path(td)))
    dest, count = proc.decode().splitlines()
    if int(count) != 132:
        raise AssertionError((dest, count))
    print(f"Remote Git library: 132 direct, 6 subdirectories, 6 offline, 6 branch moves "
          f"and 19 origin and credential checks. Raw traces in {dest}.")


if __name__ == "__main__":
    network(Path(sys.argv[1]))
