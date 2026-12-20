"""Reproduce upstream tests and documentation builds, without running anything in npm-src."""

import argparse
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

from reference import BIN, REVISION, ROOT, SOURCE, isolated_env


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


def workspace_test(target, node, env, name):
    directory = target / "workspaces" / name
    if not re.fullmatch(r"[a-z0-9-]+", name) or not (directory / "package.json").is_file():
        raise ValueError(f"unknown workspace under workspaces/: {name!r}")
    result = subprocess.run([node, ".", "test", "--ignore-scripts", "--workspace", f"workspaces/{name}",
                             "--", "--jobs=6"], cwd=target, env=env, timeout=1500, stdout=subprocess.PIPE)
    sys.stdout.buffer.write(result.stdout)
    result.check_returncode()
    lines = result.stdout.splitlines()
    plans = [int(line[3:]) for line in lines if re.fullmatch(rb"1\.\.[0-9]+", line)]
    files = [line for line in lines if re.match(rb"^ok [0-9]+ - test/", line)]
    if not files or plans != [len(files)] or b"SKIP no tests found" in result.stdout:
        raise RuntimeError(f"incomplete {name} TAP report: plans={plans!r}, files={len(files)}")
    validate_links(target)
    print(f"Upstream {name} TAP passed ({len(files)} files).", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["test", "docs", "stage-docs", "check-docs", "workspace"])
    parser.add_argument("names", nargs="*", help="directory names under workspaces/ for the workspace action")
    args = parser.parse_args()
    if bool(args.names) != (args.action == "workspace"):
        parser.error("workspace requires one or more names, other actions take no names")
    with tempfile.TemporaryDirectory(prefix="vnpm-original-") as temp:
        target, node, env = full_reference(Path(temp))
        if args.action == "test":
            root_test(target, node, env)
        elif args.action == "workspace":
            for name in args.names:
                workspace_test(target, node, env, name)
        else:
            build_docs(target, node, env)
            if args.action == "stage-docs":
                stage_docs(target)
            if args.action == "check-docs":
                from check_help import check_built_search, check_manual
                subprocess.run(["lake", "build", "vnpm"], cwd=ROOT, check=True)
                binary = target / "bin/vnpm"
                shutil.copy2(BIN / "vnpm", binary)
                check_built_search(target, binary, isolated_env)
                check_manual(target, binary, isolated_env, generated=True)


if __name__ == "__main__":
    main()
