"""Nested Git trees built from synthetic gitlinks. The source worktrees stay uninitialized."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import nullcontext
from pathlib import Path
import subprocess
import tempfile

from check_cli import snapshot, worker_count
from check_git_remote import compare, endpoint, execute, plan, sessions
from check_git_source import assert_cleanup_boundary, source
from git_fixture import serve


def putlinks(repo, env, items, extra=""):
    settings = {**env, "GIT_CONFIG_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "file"}
    for who in ("AUTHOR", "COMMITTER"):
        settings.update({f"GIT_{who}_NAME": "Test", f"GIT_{who}_EMAIL": "test@localhost",
                         f"GIT_{who}_DATE": "2024-04-02T10:01:02+0000"})

    def git(*args):
        return subprocess.check_output(["/usr/bin/git", *args], cwd=repo, env=settings, stderr=subprocess.PIPE,
                                       timeout=10).decode().strip()

    # Each new fixture commit starts from the same synthetic base tree.
    git("read-tree", "v2.0.0^{tree}")
    text = ""
    for path, url, commit in items:
        text += f'[submodule "{path}"]\n\tpath = {path}\n\turl = {url}\n'
        git("update-index", "--add", "--cacheinfo", f"160000,{commit},{path}")
    (repo / ".gitmodules").write_text(text + extra)
    git("add", ".gitmodules")
    git("commit", "-m", "pin child")
    return git("rev-parse", "HEAD")


def samples(url):
    for cmd in ["view", "pack", "install --no-progress"]:
        for ref in ["", "#path:deps/first", "#path:deps/first/nested", "#path:deps/first/sub",
                    "#v1.0.0", "#semver:^1"]:
            yield f"{cmd} --ignore-scripts --allow-git=all {url}{ref} --json"


def begin(base, protocol):
    return nullcontext((None, None)) if protocol == "file" else serve(base, protocol)


def location(base, server, protocol):
    if protocol == "file":
        return "git+" + (base / "source").as_uri()
    return endpoint(server, protocol) + "source"


def compare_group(npm, env, binary, isolated_env, protocol, absolute, shard):
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        base = Path(tmp)
        root = base / "fixture"
        source(base / "source", env)
        source(base / "child", env)
        grand = source(base / "inner", env)
        with begin(base, protocol) as (server, cert):
            url = location(base, server, protocol)
            baseurl = base.as_uri() + "/" if server is None else server.url
            child = putlinks(base / "child", env, [("nested", "../inner", grand[0])])
            putlinks(base / "source", env, [("deps/first", (baseurl if absolute else "../") + "child", child)])
            before = snapshot(base)
            values = []
            for i, cmd in enumerate(samples(url)):
                if i % 2 != shard:
                    continue
                key = f"modules-{protocol}-{absolute}-{i}"
                args = (npm, binary, isolated_env, server, cert, protocol, root)
                old = "#v1.0.0" in cmd or "#semver:" in cmd
                tree = ["source"] if old else ["source", "child", "inner"]
                count = 1 if cmd.startswith("view ") else 3
                traffic = [] if protocol == "file" else plan(protocol, tree * count)
                a, b = [execute(*args, key, cmd, lean) for lean in (False, True)]
                if a[0][0]:
                    raise AssertionError((cmd, a[0][:3]))
                left = 0
                if not cmd.startswith("view "):
                    left = assert_cleanup_boundary(key, a[0], b[0])
                    if sessions(protocol, a[1]) != traffic:
                        raise AssertionError((key, traffic, sessions(protocol, a[1])))
                    a = execute(*args, key + "-drained", cmd, False, drain=True)
                compare(key, cmd, protocol, a, b, traffic)
                values.append(left)
            if snapshot(base) != before:
                raise AssertionError("modified submodule repository")
            return values


def check_git_modules(npm, env, binary, isolated_env):
    protocols = ["file", "git", "http", "https"]
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        groups = [pool.submit(compare_group, npm, env, binary, isolated_env, p, absolute, shard)
                  for p in protocols for absolute in (False, True) for shard in range(2)]
        values = [v for group in groups for v in group.result()]
    residue = [v for v in values if v]
    print(f"Git submodules: {len(values)-len(residue)} CLI matches. "
          f"Separate upstream temporary file counts: {residue}")
    controls(npm, env, binary, isolated_env)


def controls(npm, env, binary, isolated_env):
    count = 0
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        parent = Path(tmp)
        base = parent / "group"
        base.mkdir()
        root = parent / "run"
        repo = base / "source"
        commits = source(repo, env)
        ids = source(base / "child", env)
        source(parent / "outside", env)
        (base / "redirect").symlink_to(parent / "outside")
        linked = base / "linked"
        linked.mkdir()
        (linked / ".git").symlink_to(parent / "outside" / ".git")
        other = base / "other"
        source(other, env)
        (other / ".git/objects/info/alternates").write_text(str(parent / "outside/.git/objects") + "\n")

        def refused(server=None, protocol="file", expected=b"EGIT", visits=None):
            nonlocal count
            count += 1
            cmd = "view --allow-git=all --ignore-scripts --json " + location(base, server, protocol)
            before = snapshot(parent)
            result, requests = execute(npm, binary, isolated_env, server, None, protocol, root,
                                       f"modules-guard-{count}", cmd, True)
            if (result[0] != 1 or expected not in result[2] or snapshot(parent) != before or
                    sessions(protocol, requests) != (visits or []) or any(k.startswith("tmp/") for k in result[3])):
                raise AssertionError((count, cmd, result[:3], sessions(protocol, requests)))

        for url in ["../../outside", "../redirect", "../linked", "../other", "../nonexistent",
                    "https://127.0.0.1:15678/child", "file:///directory/not-in-test-boundary"]:
            putlinks(repo, env, [("lib", url, ids[0])])
            refused()
        for extra in ["\turl = ../child\n", "\tpath = lib2\n", "\tupdate = merge\n",
                      '[include]\n\tpath = ../ignored\n', '[submodule "other"]\n\tpath = lib\n\turl = ../child\n']:
            putlinks(repo, env, [("lib", "../child", ids[0])], extra)
            refused()
        putlinks(repo, env, [("lib", "../child", "f" * 40)])
        refused(expected=b"reference could not be found")
        putlinks(repo, env, [(f"m{i}", "../child", ids[0]) for i in range(129)])
        refused(expected=b"EFBIG")

        # Use a chain of parent commits in the same store. Each hash names
        # an already existing object, with no self-referential Git objects.
        tip = commits[0]
        for i in range(13):
            tip = putlinks(repo, env, [("m", "../source", tip)])
        refused(expected=b"EFBIG")

        with serve(base, "http") as (server, cert):
            targets = [(base / "child").as_uri(), "../child?token=synthetic", "file:///child",
                       server.url.replace("http:", "https:") + "child",
                       server.url.replace("127.0.0.1", "localhost") + "child"]
            for target in targets:
                putlinks(repo, env, [("lib", target, ids[0])])
                refused(server, "http", visits=plan("http", ["source"]))
    print(f"Git submodules: {count} separate path, origin, commit, configuration and quota checks passed.")
