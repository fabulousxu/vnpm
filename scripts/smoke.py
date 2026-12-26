"""Exercise vnpm with all upstream smoke files, unchanged, inside a private network."""

import argparse
from contextlib import nullcontext
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

import package_release as release
import smoke_registry
import smoke_snapshot
from reference import ROOT, check_temp_root, isolated_env
from upstream import full_reference, launcher_env, validate_links, workspace_test


def fixed_inputs(directory):
    return {name: release.file_hash(path) for name, path in release.files(directory)}


def check_unchanged(directory, pinned):
    for name, digest in pinned.items():
        path = directory / name
        if path.resolve(strict=True) != path or release.file_hash(path) != digest:
            raise AssertionError(f"test input modified: {name}")


def development(app, reference):
    """The harness resolves CLI_ROOT from cwd and asserts package and link names.
    Only this temporary test installation exposes the npm and npx names.
    The docs are already generated. Recheck their inventory before running pack.
    """
    tests = app / "smoke-tests"
    shutil.copytree(reference / "smoke-tests", tests, symlinks=True)
    validate_links(tests)
    # Development dependencies reside outside the application. Avoid loading
    # the original package as a command, including after self-replacement.
    (app.parent / "node_modules").symlink_to(reference / "node_modules", target_is_directory=True)
    release.write_json(app / "docs/package.json", {
        "name": "@vnpm/docs", "version": "0.1.0", "private": True,
        "scripts": {"build": "node check.cjs"},
    })
    (app / "docs/check.cjs").write_text("""
const fs = require('node:fs')
const crypto = require('node:crypto')
const path = require('node:path')
const files = require('../inventory.json').files
for (const [name, entry] of Object.entries(files)) {
  const bytes = fs.readFileSync(path.join(__dirname, '..', name))
  if (crypto.createHash('sha256').update(bytes).digest('hex') !== entry.sha256)
    throw new Error('changed distribution file: ' + name)
}
""")
    return tests


def run(mode, fixtures=False, snapshot_root=None):
    release.require_loopback()
    if snapshot_root is not None and not fixtures:
        raise ValueError("a snapshot requires the isolated registry")
    snapshot = smoke_snapshot.load(snapshot_root) if snapshot_root is not None else None
    with tempfile.TemporaryDirectory(prefix="vnpm-smoke-", dir=check_temp_root()) as temp:
        base = Path(temp)
        if mode == "original":
            reference, node, env = full_reference(base)
            tests = reference / "smoke-tests"
            pinned = fixed_inputs(tests)
            ctx = smoke_registry.endpoint(reference, env, snapshot) if fixtures else nullcontext(env)
            with ctx as test_env:
                workspace_test(reference, node, test_env, "smoke-tests", fixtures=False)
            check_unchanged(tests, pinned)
            return
        source, reference = release.prepare(base)
        package = release.manifest()
        metadata = json.loads((source / "package.json").read_bytes())
        package.update(name=metadata["name"], version=metadata["version"],
                       bin=metadata["bin"], private=False,
                       workspaces=["docs", "smoke-tests"],
                       scripts={"prepack": metadata["scripts"]["prepack"]})
        app = base / "candidate"
        release.stage(app, source, reference, package=package)
        tests = development(app, reference)
        pinned = fixed_inputs(reference / "smoke-tests")
        if fixed_inputs(tests) != pinned:
            raise AssertionError("the smoke harness differs from the pinned copy")
        project = base / "harness"
        project.mkdir()
        driver = Path(shutil.which("node")).resolve()
        env = isolated_env(project)
        env["PATH"] = f"{driver.parent}:/usr/bin:/bin"
        env = launcher_env(app, env)
        if mode == "packed":
            # scripts/smoke-tests.sh bumps a build version and runs the command
            # being tested to pack itself. Never use a distribution archive with
            # a different digest than the one published into the mock registry.
            # The upstream workflow identifies the npm revision with GITHUB_SHA
            # (40 hex digits). This checkout of vnpm uses SHA-256 Git objects.
            version = f"{package['version']}-{release.REVISION}.0"
            subprocess.run([driver, ".", "version", version, "--ignore-scripts", "--no-git-tag-version"],
                           cwd=app, env=env, check=True, timeout=90)
            if json.loads((app / "package.json").read_bytes()) != {**package, "version": version}:
                raise AssertionError("unexpected version changes")
            record = app / "inventory.json"
            inventory = json.loads(record.read_bytes())
            inventory["files"]["package.json"]["sha256"] = release.file_hash(app / "package.json")
            record.write_text(json.dumps(inventory, indent=2) + "\n")
            subprocess.run([driver, ".", "pack", ".", "--pack-destination", str(base)],
                           cwd=app, env=env, check=True, timeout=180)
            tarball = base / f"npm-{version}.tgz"
            subprocess.run([driver, app / "bin/npm-cli.js", "install", "--global", "--offline",
                            "--no-audit", "--ignore-scripts", str(tarball)],
                           cwd=project / "project", env=env, check=True, timeout=180)
            prefix = project / "prefix"
            env["PATH"] = str(prefix / "bin") + os.pathsep + env["PATH"]
            env["SMOKE_PUBLISH_TARBALL"] = str(tarball)
            reported = subprocess.check_output([prefix / "bin/npm", "--version"], env=env, cwd=app)
            if reported != (version + "\n").encode():
                raise AssertionError((reported, version))
            for name in ("npm", "npx"):
                actual = Path(shutil.which(name, path=env["PATH"])).resolve()
                want = prefix / f"lib/node_modules/npm/bin/{name}-cli.js"
                if actual != want:
                    raise AssertionError((actual, want))
        # Use the candidate for the outer workspace as well as the test children.
        ctx = smoke_registry.endpoint(reference, env, snapshot) if fixtures else nullcontext(env)
        with ctx as test_env:
            result = subprocess.run([driver, ".", "test", "--ignore-scripts", "--workspace", "smoke-tests"],
                                    cwd=app, env=test_env, timeout=1500, stdout=subprocess.PIPE)
            # Flush TAP even when the registry reports missing inputs on exit.
            sys.stdout.buffer.write(result.stdout)
            sys.stdout.buffer.flush()
        check_unchanged(tests, pinned)
        files = re.findall(rb"^(?:not )?ok [0-9]+ - test/([^ ]+\.js)", result.stdout, re.M)
        expected = sorted(path.name.encode() for path in (tests / "test").glob("*.js"))
        if sorted(files) != expected or len(files) != 7 or b"SKIP no tests found" in result.stdout:
            raise RuntimeError(f"incomplete {mode} smoke run: {files}")
        result.check_returncode()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["original", "development", "packed"])
    parser.add_argument("--fixture-registry", action="store_true")
    parser.add_argument("--large-snapshot", type=Path, help="read verified offline data under this directory")
    args = parser.parse_args()
    if args.large_snapshot is not None and not args.fixture_registry:
        parser.error("--large-snapshot requires --fixture-registry")
    if args.fixture_registry:
        smoke_registry.isolate()
    else:
        release.isolate()
    if args.mode != "original":
        subprocess.run(["lake", "build", *release.NATIVE], cwd=ROOT, check=True)
    run(args.mode, args.fixture_registry, args.large_snapshot.absolute() if args.large_snapshot else None)
