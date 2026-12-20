"""Compare vnpm with a temporary export of the pinned npm commit, offline."""

import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

from check_argv import check_argv
from check_data import check_json, check_suggest
from check_cli import check_cases, path_cases, usage_cases, unknown_cases
from help_data import check_data, metadata


ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / ".lake/build/bin"
SOURCE = Path(os.environ.get("NPM_SRC", "~/projects/npm-src")).expanduser().resolve()
REVISION = "7acc37758c66bd6c7fb04d80e21b61c2e886a71a"


def export_reference(dest):
    # Avoid the working tree, including its ignored dependencies and absolute symlinks.
    archive = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION, "--",
        "package.json", "index.js", "bin", "lib", "node_modules",
        ":(glob)workspaces/*/lib/**", ":(glob)workspaces/*/package.json",
    ])
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        tar.extractall(dest, filter="data")
    for manifest in (dest / "workspaces").glob("*/package.json"):
        name = json.loads(manifest.read_text())["name"]
        link = dest / "node_modules" / name
        link.parent.mkdir(parents=True, exist_ok=True)
        link.symlink_to(manifest.parent, target_is_directory=True)


def isolated_env(base):
    for directory in ("project", "home", "prefix", "cache", "tmp"):
        (base / directory).mkdir()
    return {
        "PATH": os.environ["PATH"],
        "HOME": str(base / "home"),
        "TMPDIR": str(base / "tmp"),
        "NODE_DISABLE_COMPILE_CACHE": "1",
        "npm_config_cache": str(base / "cache"),
        "npm_config_prefix": str(base / "prefix"),
        "npm_config_userconfig": str(base / "home/.npmrc"),
        "npm_config_globalconfig": str(base / "prefix/npmrc"),
        "npm_config_offline": "true",
        "npm_config_update_notifier": "false",
    }


def check_names(npm, env):
    # Use upstream deref directly, including its bundled abbrev implementation.
    oracle = r"""
        const {commands, aliases, deref} = require('./lib/utils/cmd-list.js')
        const cases = new Set(['', 'thisisnotacommand', 'birthday', 'Install', '安装', '--'])
        for (const key of [...commands, ...Object.keys(aliases)]) {
          for (let i = 1; i <= key.length; ++i) {
            const prefix = key.slice(0, i)
            cases.add(prefix)
            cases.add(prefix.replace(/-([a-z])/g, (_, c) => c.toUpperCase()))
          }
        }
        const inputs = [...cases]
        console.log(JSON.stringify({commands, aliases, inputs, results: inputs.map(deref)}))
    """
    expected = json.loads(subprocess.check_output(
        ["node", "--no-global-search-paths", "-e", oracle], cwd=npm, env=env, timeout=30
    ))
    inputs = expected["inputs"]
    actual = json.loads(subprocess.check_output(
        [BIN / "resolveProbe", *inputs], cwd=npm.parent / "project", env=env, timeout=30
    ))
    for field in ("commands", "aliases"):
        if actual[field] != expected[field]:
            raise SystemExit(f"{field} differ: npm={expected[field]!r}, vnpm={actual[field]!r}")
    for key, want, got in zip(inputs, expected["results"], actual["results"], strict=True):
        if want != got:
            raise SystemExit(f"{key!r}: npm={want!r}, vnpm={got!r}")
    print(f"Catalog and {len(inputs)} command-name inputs match npm {REVISION[:12]}.")


def run_version(base, argv):
    base.mkdir()
    env = isolated_env(base)
    proc = subprocess.run(argv, cwd=base / "project", env=env, capture_output=True, timeout=30)
    if any((base / "cache").iterdir()):
        raise SystemExit(f"{argv!r} wrote cache entries during version lookup")
    return proc.returncode, proc.stdout, proc.stderr


def main():
    subprocess.run(["lake", "build", "vnpm", "resolveProbe", "argvProbe", "dataProbe"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(prefix="vnpm-") as tmp:
        base = Path(tmp)
        npm = base / "npm"
        export_reference(npm)
        env = isolated_env(base)
        check_names(npm, env)
        check_argv(npm, env, BIN / "argvProbe")
        check_json(npm, env, BIN / "dataProbe")
        check_suggest(npm, env, BIN / "dataProbe")
        version = json.loads((npm / "package.json").read_text())["version"]
        cli = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
        for flag in ("-v", "--version"):
            expected = run_version(base / f"npm-{flag}", [*cli, flag])
            actual = run_version(base / f"vnpm-{flag}", [BIN / "vnpm", flag])
            if expected != (0, f"{version}\n".encode(), b"") or actual != expected:
                raise SystemExit(f"{flag}: npm={expected!r}, vnpm={actual!r}")
            print(f"{flag} matches npm {version} (exit, stdout, stderr, empty cache).")
        version_args = [
            ["install", "--version"], ["--version", "--versions"], ["--version", "--json"],
            ["--prefix", "dir", "-v"], ["-gv"], ["--no-version=false"],
            ["-v", "--unknown"], ["--ver"], ["-ws"], ["-v", "--bef", "2022-01-01"],
        ]
        for i, args in enumerate(version_args):
            expected = run_version(base / f"npm-{i}", [*cli, *args])
            actual = run_version(base / f"vnpm-{i}", [BIN / "vnpm", *args])
            if expected != actual:
                raise SystemExit(f"{args}: npm={expected!r}, vnpm={actual!r}")
        print(f"{len(version_args)} early-exit and argument error cases match.")
        check_cases("prefix / root", path_cases(), npm, BIN / "vnpm", isolated_env)
        check_data(npm, env)
        # Identical installation root keeps absolute paths in the help footer byte-comparable.
        local_bin = npm / "bin/vnpm"
        shutil.copy2(BIN / "vnpm", local_bin)
        docs = metadata(npm, env)["docs"]
        check_cases("Usage", usage_cases(docs), npm, local_bin, isolated_env)
        check_cases("Unknown commands", unknown_cases(), npm, local_bin, isolated_env)


if __name__ == "__main__":
    main()
