"""Reproduce upstream tests and documentation builds, without running anything in npm-src."""

import argparse
from contextlib import nullcontext
import os
import re
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile

from build_manual import verified_markdown
from reference import BIN, REVISION, ROOT, SOURCE, check_temp_root, isolated_env


def validate_links(target, rebase=False):
    for path in target.rglob("*"):
        if not path.is_symlink():
            continue
        link = path.readlink()
        if rebase and link.is_absolute():
            inside = link.relative_to(SOURCE)
            path.unlink()
            path.symlink_to(os.path.relpath(target / inside, path.parent))
        if not path.resolve().is_relative_to(target):
            raise RuntimeError(f"upstream symlink escapes temporary checkout: {path}")


def full_reference(base):
    check_temp_root(base)
    target = base / "npm"
    if target.resolve().is_relative_to(SOURCE):
        raise RuntimeError("temporary directory is inside npm-src")
    target.mkdir()
    # Include installed development dependencies for the real TAP / docs drivers.
    # Restore every tracked file (including vendored modules) from the pinned commit.
    for path in ("node_modules", "docs/node_modules"):
        source = SOURCE / path
        if source.is_symlink() or not source.is_dir():
            raise RuntimeError(f"missing local development dependencies: {source}")
        shutil.copytree(source, target / path, symlinks=True)
    validate_links(target, rebase=True)
    with tempfile.TemporaryFile(dir=base) as fp:
        subprocess.run(["git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION],
                       stdout=fp, check=True)
        fp.seek(0)
        with tarfile.open(fileobj=fp) as tar:
            tar.extractall(target, filter="data")
    validate_links(target)
    node = Path(shutil.which("node")).resolve()
    env = isolated_env(base)
    env.update(PATH=f"{node.parent}:/usr/bin:/bin", GIT_AUTHOR_NAME="vnpm-test",
               GIT_COMMITTER_NAME="vnpm-test", GIT_AUTHOR_EMAIL="test@localhost",
               GIT_COMMITTER_EMAIL="test@localhost")
    localedata = BIN.parent / "locales"
    if (localedata / "sk").is_dir():
        env["LOCPATH"] = str(localedata.resolve())
    return target, node, env


def build_docs(target, node, env):
    subprocess.run([node, "docs/bin/build.js"], cwd=target, env=env, check=True, timeout=180)
    validate_links(target)
    for directory, count in [("docs/content", 87), ("docs/output", 89), ("man", 89)]:
        files = list((target / directory).glob("*/*"))
        if len(files) != count or any(f.is_symlink() or not f.is_file() for f in files):
            raise RuntimeError(f"expected {count} files in {directory}, got {len(files)}")


def stage_docs(target):
    root = BIN.parent
    if root.resolve() != ROOT / ".lake/build":
        raise RuntimeError("refusing to write through a symlinked build path")
    markdown = verified_markdown(target)
    for name in ("docs/content", "docs/output", "man"):
        dest = root / name
        if dest.resolve() != dest or dest.is_symlink():
            raise RuntimeError(f"refusing to update symlink {dest}")
        for source in (target / name).glob("*/*"):
            output = dest / source.relative_to(target / name)
            if output.resolve() != output or output.is_symlink():
                raise RuntimeError(f"refusing to update symlink {output}")
            output.parent.mkdir(parents=True, exist_ok=True)
            # Replacing a directory entry cannot write through an existing hardlink.
            with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as fp:
                if name == "docs/content":
                    fp.write(markdown[source.relative_to(target / name).as_posix()])
                else:
                    fp.write(source.read_bytes())
            Path(fp.name).chmod(0o644)
            Path(fp.name).replace(output)
    print(f"Staged npm {REVISION[:12]} documentation in {root}")


def root_test(target, node, env):
    result = subprocess.run([node, ".", "test", "--ignore-scripts", "--", "--jobs=6"],
                            cwd=target, env=env, timeout=900, stdout=subprocess.PIPE)
    sys.stdout.buffer.write(result.stdout)
    result.check_returncode()
    # A subprocess with missing TAP output can still report a successful exit.
    lines = result.stdout.splitlines()
    plans = [line for line in lines if re.fullmatch(rb"1\.\.[0-9]+", line)]
    passed = [line for line in lines if re.match(rb"^ok [0-9]+ - test/", line)]
    if plans != [b"1..129"] or len(passed) != 129 or b"SKIP no tests found" in result.stdout:
        raise RuntimeError(f"incomplete root TAP report: plans={plans!r}, files={len(passed)}")


WORKSPACE_PLANS = {
    "config": 11, "libnpmaccess": 1, "libnpmdiff": 5, "libnpmexec": 9,
    "libnpmfund": 1, "libnpmorg": 1, "libnpmpack": 1, "libnpmpublish": 2,
    "libnpmsearch": 1, "libnpmteam": 1, "libnpmversion": 8, "arborist": 60,
    "docs": 1, "mock-globals": 1, "mock-registry": 1, "smoke-tests": 7,
}


def launcher_env(target, env):
    # Preserve the POSIX global layout after npm-replace-global uninstalls
    # its temporary npm. Never resolve npm or npx from the user's prefix.
    launchers = target.parent / "launchers"
    launchers.mkdir(exist_ok=True)
    env = {**env, "PATH": str(launchers) + os.pathsep + env["PATH"]}
    for command in ("npm", "npx"):
        entry = target / "bin" / (command + "-cli.js")
        link = launchers / command
        if not link.is_symlink():
            link.symlink_to(entry)
        if not entry.is_file() or Path(shutil.which(command, path=env["PATH"])).resolve() != entry:
            raise RuntimeError(f"missing isolated launcher: {command}")
    return env


def lint_all(target, node, env):
    from upstream_registry import require_loopback
    require_loopback()
    # template-oss-check inspects the Git index. Isolate it and its objects.
    clone = target.parent / "lint-clone"
    env = {**launcher_env(target, env), "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0",
           "GIT_ALLOW_PROTOCOL": "file", "LC_ALL": "C"}
    # template-oss reads origin's HEAD, its branch names and the public
    # upstream URL. Use a second local object store for all remote reads.
    mirror = target.parent / "origin.git"
    subprocess.run(["git", "--no-optional-locks", "clone", "--no-hardlinks", "--bare",
                    "--quiet", SOURCE, mirror], cwd=target.parent, env=env, check=True, timeout=180)
    refs = subprocess.check_output(["git", "--no-optional-locks", "-C", SOURCE, "for-each-ref",
                                    "--format=%(refname:strip=3) %(objectname)", "refs/remotes/origin/release/"],
                                   cwd=target.parent, env=env, text=True, timeout=30)
    for line in refs.splitlines():
        name, commit = line.split()
        subprocess.run(["git", "update-ref", "refs/heads/" + name, commit], cwd=mirror, env=env, check=True)
    subprocess.run(["git", "update-ref", "refs/heads/latest", REVISION], cwd=mirror, env=env, check=True)
    subprocess.run(["git", "symbolic-ref", "HEAD", "refs/heads/latest"], cwd=mirror, env=env, check=True)
    subprocess.run(["git", "clone", "--no-hardlinks", "--no-checkout", "--quiet", mirror, clone],
                   cwd=target.parent, env=env, check=True, timeout=180)
    (clone / ".git").rename(target / ".git")
    for tail in (["update-ref", "--no-deref", "HEAD", REVISION], ["read-tree", REVISION],
                 ["checkout-index", "--all", "--force"],
                 ["remote", "add", "upstream", "https://github.com/npm/cli.git"]):
        subprocess.run(["git", *tail], cwd=target, env=env, check=True, timeout=120)
    validate_links(target)
    subprocess.run([node, ".", "run", "lint-all"], cwd=target, env=env, check=True, timeout=1500)
    subprocess.run(["git", "diff", "--exit-code", REVISION], cwd=target, env=env, check=True, timeout=120)
    print("Upstream lint-all and postlint passed.")


def workspace_test(target, node, env, name, *, fixtures=False, coverage_entry=None, added=(), adapter_map=None):
    path = name if name in ("docs", "mock-globals", "mock-registry", "smoke-tests") else f"workspaces/{name}"
    directory = target / path
    if not re.fullmatch(r"[a-z0-9-]+", name) or not (directory / "package.json").is_file():
        raise ValueError(f"unknown workspace under workspaces/: {name!r}")
    args = [node, ".", "test", "--ignore-scripts", "--workspace", path]
    if name == "smoke-tests":
        from upstream_registry import require_loopback
        require_loopback()
        env = launcher_env(target, env)
    else:
        args += ["--", "--jobs=6"]
        if adapter_map is not None:
            args.append("--coverage-map=" + str(adapter_map))
    context = nullcontext(env)
    if fixtures and name == "arborist":
        from upstream_registry import fixture_registry
        context = fixture_registry(target, env)
    with context as test_env:
        result = subprocess.run(args, cwd=target, env=test_env, timeout=1500, stdout=subprocess.PIPE)
        sys.stdout.buffer.write(result.stdout)
        sys.stdout.buffer.flush()
    result.check_returncode()
    lines = result.stdout.splitlines()
    plans = [int(line[3:]) for line in lines if re.fullmatch(rb"1\.\.[0-9]+", line)]
    files = [line for line in lines if re.match(rb"^ok [0-9]+ - test/", line)]
    paths = [line.split(b" - ", 1)[1].split(b" #")[0].decode() for line in files]
    extensions = [path for path in paths if path in added]
    if (not files or plans != [len(files)] or WORKSPACE_PLANS.get(name) != len(files) - len(extensions) or
            sorted(extensions) != sorted(added) or
            b"SKIP no tests found" in result.stdout):
        raise RuntimeError(f"incomplete {name} TAP report: plans={plans!r}, files={len(files)}")
    if coverage_entry is not None:
        pattern = rb"^\s*" + re.escape(coverage_entry.encode()) + rb"\s*\|\s*([0-9.]+)"
        rows = [match for line in lines if (match := re.match(pattern, line))]
        if not rows or any(float(row[1]) != 100 for row in rows) or not any(
                re.match(rb"^All files(?:\s*\|\s*100){4}\s*\|", line) for line in lines):
            raise RuntimeError(f"missing TAP coverage for {name}/{coverage_entry}")
    validate_links(target)
    subject = "vnpm adapter" if coverage_entry is not None else "Upstream"
    print(f"{subject} {name} TAP passed ({len(files)} files).", flush=True)
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["test", "docs", "stage-docs", "check-docs", "workspace", "lint-all"])
    parser.add_argument("--fixture-registry", action="store_true",
                        help="use the isolated Arborist fixture metadata server")
    parser.add_argument("names", nargs="*", help="workspace directory names")
    args = parser.parse_args()
    if bool(args.names) != (args.action == "workspace"):
        parser.error("workspace requires one or more names, other actions take no names")
    if args.fixture_registry and "arborist" not in args.names:
        parser.error("--fixture-registry requires the arborist workspace")
    # npm_config_offline alone cannot constrain direct calls into Arborist
    # or the production-registry smoke tests. Never fall back to live access.
    if args.action in ("test", "workspace", "lint-all"):
        if [name for _, name in socket.if_nameindex()] != ["lo"]:
            shell = ROOT / "scripts/loopback.sh"
            os.execv("/bin/bash", ["bash", str(shell), sys.executable, str(Path(__file__).resolve()),
                                    *sys.argv[1:]])
    with tempfile.TemporaryDirectory(prefix="vnpm-original-", dir=check_temp_root()) as temp:
        target, node, env = full_reference(Path(temp))
        if args.action == "test":
            root_test(target, node, env)
        elif args.action == "lint-all":
            lint_all(target, node, env)
        elif args.action == "workspace":
            for name in args.names:
                workspace_test(target, node, env, name, fixtures=args.fixture_registry)
        else:
            build_docs(target, node, env)
            if args.action == "stage-docs":
                stage_docs(target)
            if args.action == "check-docs":
                from check_help import check_built_search, check_manual
                verified_markdown(target)
                subprocess.run(["lake", "build", "vnpm"], cwd=ROOT, check=True)
                binary = target / "bin/vnpm"
                shutil.copy2(BIN / "vnpm", binary)
                check_built_search(target, binary, isolated_env)
                check_manual(target, binary, isolated_env, generated=True)


if __name__ == "__main__":
    main()
