"""libnpmversion Git integration, local repositories and controlled hooks only."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case, check_cases, fixture, snapshot, worker_count
from check_pkg import project


@dataclass(frozen=True)
class GitCase:
    args: str
    tag: str = ""
    dirty: str = ""
    lock: str = ""
    hook: str = ""
    lifecycle: str = ""


def cases():
    # test/{enforce-clean,version,commit,tag,retrieve-tag}.js.
    return [
        GitCase("patch"), GitCase("minor", lock="tracked"), GitCase("major", lock="untracked"),
        GitCase("minor", lock="ignored"), GitCase("patch", lock="invalid"),
        GitCase("patch --no-git-tag-version", lock="tracked"),
        GitCase("patch --tag-version-prefix=release- -m 'bump %s to %s'"),
        GitCase("preminor --preid beta --json"), GitCase("1.0.0 --allow-same-version"),
        GitCase("1.0.0 --allow-same-version", "v1.0.0"), GitCase("1.0.0"),
        GitCase("patch", dirty="tracked"), GitCase("patch --json", dirty="staged"),
        GitCase("patch --force", dirty="tracked"), GitCase("patch --force", dirty="staged"),
        GitCase("patch", dirty="untracked"), GitCase("patch --no-git-tag-version", dirty="tracked"),
        GitCase("patch", "v1.0.1"), GitCase("patch --json", "v1.0.1"),
        GitCase("major", hook="ok"), GitCase("major", hook="fail"),
        GitCase("major --no-commit-hooks", hook="fail"),
        GitCase("from-git --no-git-tag-version", "release-1.3.4"),
        GitCase("from-git --no-git-tag-version", "x0.1.9-test.1+build"),
        GitCase("from-git", "release-2.0.0"), GitCase("from-git", "v1.0.0"),
        GitCase("from-git --json", "a.b.c"), GitCase("from-git", "one"),
        GitCase("minor", lifecycle="success", lock="tracked"),
        GitCase("patch", lifecycle="preversion"), GitCase("patch", lifecycle="version"),
        GitCase("patch", lifecycle="postversion"), GitCase("patch", lifecycle="success", hook="fail"),
        GitCase("patch", "v1.0.1", lifecycle="success"),
        GitCase("patch", lifecycle="success", dirty="tracked"),
        GitCase("patch --force", lifecycle="success", dirty="tracked"),
        GitCase("from-git --json"), GitCase("from-git --force", "v1.3.4", dirty="tracked"),
    ]


def evaluate(case, base, cli, isolated_env):
    # Keep Git's inode/timestamp caches in a separate admin directory. Compare
    # the entire fixture, index entries, refs, object database and working tree.
    root = base / "fixture"
    admin = base / "gitdir"
    root.mkdir()
    files = {**project({"name": "demo", "version": "1.0.0"}), "project/README.md": "clean\n"}
    if case.lifecycle:
        events = ["preversion", "version", "postversion"]
        record = "echo $npm_lifecycle_event >> events; git rev-parse HEAD >> events; git tag >> events"
        scripts = {event: record + ("; exit 17" if case.lifecycle == event else "") for event in events}
        files.update(project({"name": "demo", "version": "1.0.0", "scripts": scripts}))
    if case.lock == "ignored":
        files["project/.gitignore"] = "package-lock.json\n"
    cwd, env = fixture(Case([], files=files), root, isolated_env)
    env.update({
        "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": "file",
        "GIT_CEILING_DIRECTORIES": str(root), "TZ": "UTC", "LC_ALL": "C",
    })
    for role in ("AUTHOR", "COMMITTER"):
        env.update({f"GIT_{role}_NAME": "Fixture", f"GIT_{role}_EMAIL": "fixture@example.test",
                    f"GIT_{role}_DATE": "2001-01-01T00:00:00 +0000"})

    def git(*args):
        return subprocess.run(["git", *args], cwd=cwd, env=env, capture_output=True, check=True,
                              timeout=15).stdout

    git("init", "-q", "--initial-branch=main", "--separate-git-dir=" + str(admin))
    lock = cwd / "package-lock.json"
    data = '{"version":"1.0.0","lockfileVersion":3,"packages":{"":{"version":"1.0.0"}}}'
    if case.lock in ("tracked", "invalid"):
        lock.write_text(data if case.lock == "tracked" else "{")
    git("add", ".")
    git("commit", "-q", "-m", "initial")
    if case.tag:
        git("tag", case.tag)
    if case.lock in ("ignored", "untracked"):
        lock.write_text(data)
    if case.dirty:
        target = cwd / ("README.md" if case.dirty != "untracked" else "extra.md")
        target.write_text("dirty\n")
        if case.dirty == "staged":
            git("add", "README.md")
    if case.hook:
        hook = admin / "hooks/pre-commit"
        hook.parent.mkdir(exist_ok=True)
        hook.write_text("#!/bin/sh\nprintf ran > hook.log\n" + ("exit 5\n" if case.hook == "fail" else ""))
        hook.chmod(0o755)
    script_options = [] if case.lifecycle else ["--ignore-scripts"]
    proc = subprocess.run([*cli, "version", *shlex.split(case.args), *script_options], cwd=cwd,
                          env=env, capture_output=True, timeout=30)
    return {
        "exit": proc.returncode, "stdout": proc.stdout, "stderr": proc.stderr,
        "files": snapshot(root), "refs": git("show-ref", "--head", "--dereference"),
        "status": git("status", "--porcelain=v1", "--ignored", "-uall"),
        "index": git("ls-files", "--stage"), "objects": git("cat-file", "--batch-all-objects", "--batch"),
    }


def compare(case, npm, binary, isolated_env):
    with tempfile.TemporaryDirectory(dir=npm.parent, prefix="git-pair-") as tmp:
        base = Path(tmp)
        expected = evaluate(case, base, ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"],
                            isolated_env)
        shutil.rmtree(base / "fixture")
        shutil.rmtree(base / "gitdir")
        actual = evaluate(case, base, [binary], isolated_env)
        if expected != actual:
            return "\n".join([repr(case), *(
                f"{k}: npm={v!r}, vnpm={actual[k]!r}" for k, v in expected.items() if actual[k] != v
            )])


def check_git(npm, binary, isolated_env):
    inputs = cases()
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        diffs = [d for d in pool.map(lambda case: compare(case, npm, binary, isolated_env), inputs) if d]
    if diffs:
        raise SystemExit("\n".join(diffs))
    print(f"Version Git: {len(inputs)} CLI cases match (exit, streams, files, refs, index, objects).")
    node = shutil.which("node")
    if not node:
        raise SystemExit("Node is required for missing-Git tests")
    missing = [Case("version " + args + " --ignore-scripts", files=project({}),
                    dirs=("project/.git",), env={"PATH": "{BASE}/tools"}, links={"tools/node": node})
               for args in ["from-git", "from-git --json", "patch", "minor --json",
                            "prepatch --no-git-tag-version"]]
    missing += [Case("version from-git --no-git-tag-version --ignore-scripts " + flag,
                     env={"GIT_CEILING_DIRECTORIES": "{BASE}"}, files=project({}))
                for flag in ["", "--json"]]
    check_cases("Git lookup errors", missing, npm, binary, isolated_env)
