"""Local Git library. Only synthetic, isolated repositories are used."""

import base64
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

from check_api_pack_git import execute, payload, same
from check_cli import snapshot, worker_count
from check_git_modules import putlinks
from check_git_source import source
from reference import BIN, ROOT, isolated_env

VERSIONS = ["1.0.0", "1.2.0", "2.0.0"]
WRITE = {"dryRun": False, "cache": True}


def cases(base, ids):
    refs = ["", "#HEAD", "#main", "#HEAD~1", "#latest", "#refs/heads/main", "#stable", "#v1.0.0",
            "#refs/tags/v1.2.0", "#semver:^1", "#semver:1.0.0", "#semver:*", "#semver:%3E%3D2",
            "#" + ids[0], "#" + ids[1][:9], "#bad", "#semver:6", "#" + ids[1] + "::path:sub"]
    for ref in refs:
        for opts in [{}, WRITE, {"allowGit": "root"}, {"allowGit": "none"}]:
            yield base + ref, opts
    for ref in ["", "#semver:*"]:
        for opts in [{"offline": True}, {"cache": True}, {"algorithms": ["sha1"]},
                     {"algorithms": ["sha256", "sha512"], "cache": True},
                     {"defaultTag": "HEAD"}, {"avoid": "1.x"}, {"avoidStrict": True, "avoid": "*"},
                     {"before": "2023-06-01"}, {"before": "2023-06-01", "npmCliConfig": []},
                     {"ignoreScripts": False}]:
            yield base + ref, opts
    for ref in ["", "#semver:^1", "#semver:6", "#v1.0.0"]:
        yield "alias@" + base + ref, {}


def inspect(data, ids, options):
    item = data[0]["ok"]
    blob = base64.b64decode(item["bytes"], validate=True)
    sha, _, subdir = item["resolved"].split("#")[1].partition("::path:")
    if sha not in ids or subdir not in ("", "sub") or item["from"] != item["resolved"]:
        raise AssertionError(item)
    version = VERSIONS[ids.index(sha)]
    write = options.get("dryRun") is False
    expected = "inner" if subdir else "sample"
    if "algorithms" not in options:
        payload(data, write, version, expected)
    for alg in options.get("algorithms", ["sha512"]):
        digest = base64.b64encode(hashlib.new(alg, blob).digest()).decode()
        if f"{alg}-{digest}" not in item["integrity"].split():
            raise AssertionError((item["integrity"], alg))
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tf:
        files = set(tf.getnames())
        manifest = json.loads(tf.extractfile("package/package.json").read())
        if manifest["version"] != version or manifest["name"] != expected:
            raise AssertionError(manifest)
        if subdir:
            if files != {"package/package.json", "package/文件"} or (
                    tf.extractfile("package/文件").read() != b"\0\xff" + version.encode()):
                raise AssertionError(files)
        elif ("package/bin.js" not in files or "package/untracked" in files or "package/other" in files
              or tf.extractfile("package/bin.js").read() != ("bin" + version).encode()):
            raise AssertionError(files)


def subdirectories(call, base, ids):
    count = 0
    for ref, index in [("", 2), ("main", 2), ("v1.0.0", 0), ("semver:^1", 1), ("latest", 1),
                       (ids[2][:9], 2)]:
        suffix = ref + ("::" if ref else "") + "path:sub"
        for opts in [{}, WRITE]:
            # JS loses the selected path from its resolved URL. Independently
            # compare each side to the corresponding literal commit control.
            folder = f"sub-{count}"
            spec = base + "#" + suffix
            pinned = base + "#" + ids[index]
            a = call(folder, spec, opts, True)
            b = call(folder, spec, opts, False)
            top = call(folder + "-root", pinned, opts, True)
            inner = call(folder + "-inner", pinned + "::path:sub", opts, True)
            inspect(top, ids, opts)
            inspect(inner, ids, opts)
            files = dict(top[2])
            if opts.get("dryRun") is False:
                version = VERSIONS[index]
                files[f"project/out/inner-{version}.tgz"] = files.pop(f"project/out/sample-{version}.tgz")
            same(folder, a, (top[0], top[1], files, top[3]))
            same(folder, b, inner)
            if a[0]["ok"]["bytes"] == b[0]["ok"]["bytes"]:
                raise AssertionError("Git subdirectory did not change the archive")
            count += 1
    return count


def safeguards(call, root, base, ids):
    for index, ref in enumerate(["", "#semver:*"]):
        for write, opts in enumerate([{}, WRITE]):
            label = f"integrity-{index}-{write}"
            spec = base + ref
            bad = dict(opts, integrity="sha512-NO")
            a = call(label, spec, bad, True)
            b = call(label, spec, bad, False)
            inspect(a, ids, opts)
            if (a[1] != b[1] or b[0]["error"]["own"]["code"] != "EINTEGRITY" or
                    any(key.startswith("project/out/") or "/content-v2/" in key for key in b[2])):
                raise AssertionError((label, b))
            good = dict(opts, integrity=a[0]["ok"]["integrity"])
            same(label, call(label + "-ok", spec, good, True), call(label + "-ok", spec, good, False))
    repo = root / "source"
    (root / "alias").symlink_to(repo)
    unsafe = ["git+" + (root / "alias").as_uri(), base + "#path:../outside",
              base + "#--help", base + "#HEAD@{2}", base + "#main..other"]
    for item in ("alternates", "config", "commondir", "gitfile", "objects"):
        target = root / item
        shutil.copytree(repo, target, symlinks=True)
        git = target / ".git"
        if item == "alternates":
            (git / "objects/info/alternates").write_text(str(repo / ".git/objects") + "\n")
        elif item == "commondir":
            (git / "commondir").write_text(str(repo / ".git") + "\n")
        elif item == "gitfile":
            shutil.rmtree(git)
            git.write_text(f"gitdir: {repo}/.git\n")
        else:
            if item == "objects":
                shutil.rmtree(git / item)
            else:
                (git / item).unlink()
            (git / item).symlink_to(repo / ".git" / item)
        unsafe.append("git+" + target.as_uri())
    for index, spec in enumerate(unsafe):
        result = call(f"unsafe-{index}", spec, WRITE, False)
        if result[0].get("error", {}).get("own", {}).get("code") != "EGIT" or result[3] or any(
                key.startswith("project/out/") or "/content-v2/" in key for key in result[2]):
            raise AssertionError((spec, result))
    return len(unsafe)


def modules(call, root, env):
    repo = root / "modules"
    source(repo, env)
    child = source(root / "child", env)
    head = putlinks(repo, env, [("deps/one", "../child", child[0]), ("deps/two", "../child", child[2])])
    prior = [snapshot(repo), snapshot(root / "child")]
    for i, suffix in enumerate(["", "::path:deps/one", "::path:deps/two/sub"]):
        spec = "git+" + repo.as_uri() + "#" + head + suffix
        label = f"links-{i}"
        a, b = (call(label, spec, WRITE, original) for original in (True, False))
        same(label, a, b)
        payload(b, True, VERSIONS[0 if i == 1 else 2], "inner" if i == 2 else "sample")
        if not i:
            blob = base64.b64decode(b[0]["ok"]["bytes"], validate=True)
            with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tf:
                for path, version in (("one", VERSIONS[0]), ("two", VERSIONS[2])):
                    pkg = json.loads(tf.extractfile(f"package/deps/{path}/package.json").read())
                    if pkg["version"] != version:
                        raise AssertionError(pkg)
    if prior != [snapshot(repo), snapshot(root / "child")]:
        raise AssertionError("Git module source changed")


def local(npm):
    dest = BIN.parent / "differential"
    dest.mkdir(parents=True, exist_ok=True)
    raw = Path(tempfile.mkdtemp(prefix="git-local-api-", dir=dest))
    print(raw, flush=True)
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)
        env = isolated_env(root)
        repo = root / "source"
        ids = source(repo, env)
        prior = snapshot(repo)
        base = "git+" + repo.as_uri()

        def call(key, spec, opts, original):
            session = root / f"case-{key}"
            session.mkdir(exist_ok=True)
            return execute(npm, session, raw / str(key), spec, opts, original)

        def compare(item):
            i, (spec, opts) = item
            a, b = (call(i, spec, opts, original) for original in (True, False))
            same(raw / str(i), a, b)
            if "ok" in b[0]:
                inspect(b, ids, opts)
            if "error" in b[0]:
                error = b[0]["error"]
                return error["own"].get("code", error["type"])
            return "ok"

        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            errors = list(pool.map(compare, enumerate(cases(base, ids))))
        if Counter(errors) != Counter({"ok": 53, "EALLOWGIT": 34, "ETARGET": 4, 1: 3, "TypeError": 2}):
            raise AssertionError(errors)
        count = subdirectories(call, base, ids)
        refused = safeguards(call, root, base, ids)
        modules(call, root, env)
        if prior != snapshot(repo):
            raise AssertionError("Source changed in a read-only Git operation")
        print(len(errors), len(errors) - errors.count('ok'), count, refused)


def check_local_api(npm):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        proc = subprocess.check_output(["bash", ROOT / "scripts/loopback.sh", sys.executable,
                                        Path(__file__).resolve(), npm], timeout=240, env=isolated_env(Path(td)))
    dest, counts = proc.decode().splitlines()
    if counts != "96 43 12 10":
        raise AssertionError((dest, counts))
    print(f"Local Git library: 96 direct (43 failures), 3 submodule, 4 known digests. "
          f"12 subdirectory differences, 4 wrong digests and 10 refusals. Raw traces in {dest}.")


if __name__ == "__main__":
    local(Path(sys.argv[1]))
