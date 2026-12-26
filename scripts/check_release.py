"""Offline archive, relocation, global self-replacement and project installation tests."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot
from check_fetch import normalize_cache
from check_release_projects import verify_projects
from check_release_api import check_diagnostic, verify_workspaces
import package_release as release
from reference import BIN, ROOT, check_temp_root, isolated_env, reference_command
from test_ports import guard


def call(command, cwd, env):
    run = subprocess.run(guard([], command), cwd=cwd, env=env, capture_output=True, timeout=100)
    if run.returncode:
        raise AssertionError((command, run.returncode, run.stdout[:2000], run.stderr[:2000]))
    return run.returncode, run.stdout, run.stderr


def check_inventory(root):
    items = json.loads((root / "inventory.json").read_text())
    if items["upstream"] != release.REVISION:
        raise AssertionError("wrong revision")
    for name, entry in items["files"].items():
        path = root / name
        if path.resolve() != path or release.file_hash(path) != entry["sha256"]:
            raise AssertionError(f"payload mismatch {path}")
        if path.stat().st_mode & 0o777 != entry["mode"]:
            raise AssertionError(f"mode mismatch {path}: {oct(path.stat().st_mode)}, {entry}")
    if release.provider.digest(root / "lib/vnpm-sigstore") != release.provider.EXPECTED:
        raise AssertionError("unexpected installed Sigstore runtime")
    return len(items["files"])


def verify_launchers(reference, root, directory, cwd, env):
    npm, npx = directory / "vnpm", directory / "vnpx"
    for link, name in [(npm, "npm"), (npx, "npx")]:
        if not link.is_symlink() or link.resolve() != root / "bin" / f"{name}-cli.js":
            raise AssertionError(f"misdirected launcher {link}")
    for command, want in (
            ([npm, "--version"], b"12.2.3\n"), ([npx, "--version"], b"12.2.3\n"),
            ([npx, "--call=echo trial"], b"trial\n"),
            ([npx, "--silent", "--call=echo trial"], b"trial\n"),
            ([npm, "config", "get", "node-gyp"], f"{root}/node_modules/node-gyp/bin/node-gyp.js\n".encode()),
            ([npm, "run", "--silent", "tools"],
             (f"{root}/bin/npm-cli.js\n{root}/node_modules/@npmcli/run-script/lib/node-gyp-bin/node-gyp\n"
              f"v{release.GYP_VERSION}\n12.2.3\n").encode()),
            ([root / "bin/node-gyp-bin/node-gyp", "--version"], f"v{release.GYP_VERSION}\n".encode()),
            ([root / "bin/npm", "-v"], b"12.2.3\n"), ([root / "bin/npx", "-v"], b"12.2.3\n")):
        result = call(command, cwd, env)
        if command == [npx, "--call=echo trial"]:
            # Even with captured streams, npm uses notice level for the npx banner.
            original = reference_command(reference, [], "npx-cli.js")
            oracle = call([*original, *command[1:]], cwd, env)
            if result != oracle or result[1] != want or not result[2]:
                raise AssertionError((command, result, oracle))
        elif result != (0, want, b""):
            raise AssertionError((command, result, want))
    help_text = call([npm, "help"], cwd, env)
    if help_text[2] or not help_text[1].endswith(f"npm@12.2.3 {root}\n".encode()):
        raise AssertionError(help_text)
    search = call([npm, "help-search", "installation"], cwd, env)
    if search[2] or b"npm help" not in search[1]:
        raise AssertionError(search)
    # The CLI entry selected after a relocation must belong to the
    # relocated tree. A version string alone cannot distinguish two copies.
    node = ["node", "--no-global-search-paths"]
    checks = [
        ([root / "bin/npm-prefix.js"], os.fsencode(env["npm_config_prefix"]) + b"\n"),
        ([root / "bin/npm-shim.js", "npm", "--version"], b"12.2.3\n"),
        ([root / "bin/npm-shim.js", "npx", "--silent", "--call=echo relocated"], b"relocated\n"),
        ([*node, ROOT / "scripts/js/launcher-platform.cjs", root],
         b'{"supervised":84,"synchronous":60,"missing":24,"failed":16}'),
    ]
    for name in ("npm", "npx"):
        selected = str(root / "bin" / ("v" + name))
        line = json.dumps(selected, ensure_ascii=False) + "\n"
        checks.append(([root / "bin/vnpm-prefix", "--select", name], line.encode()))
    for command, want in checks:
        result = call(command, cwd, env)
        if result != (0, want, b""):
            raise AssertionError(("relocated launcher", command, result, want))
    return 11 + len(checks)


def equal(label, left, right):
    if left[:3] != right[:3]:
        raise AssertionError((label, left[:3], right[:3]))
    a, b = left[3], right[3]
    for key in sorted(a.keys() | b.keys()):
        x, y = a.get(key), b.get(key)
        if x != y:
            raise AssertionError((label, key, str(x)[:640], str(y)[:640]))


def exercise(npm, archive, base, globally, raw, *, with_workspaces=False):
    pkg = {"name": "project", "version": "1.0.0", "scripts": {
        "tools": 'echo "$npm_execpath" && command -v node-gyp && node-gyp --version && node "$npm_execpath" -v'}}
    # Keep the same raw order contract as check_reify.install. With multiple
    # libuv workers the upstream removal order follows filesystem completion.
    case = Case([], files={"project/package.json": json.dumps(pkg)}, env={"UV_THREADPOOL_SIZE": "1"})
    flags = ["--ignore-scripts", "--no-audit", "--json"] + (["--global"] if globally else [])
    steps = [["install", str(archive)], ["install", str(archive)] if globally else ["ci"],
             ["uninstall", "vnpm"]]
    path = base / "用例 'with space'"
    count = 0
    projects = 0
    api_checks = 0
    diagnostic = 0
    results = {}
    for label in ("npm", "vnpm"):
        path.mkdir()
        cwd, env = fixture(case, path, isolated_env)
        root = (path / "prefix/lib" if globally else cwd) / "node_modules/vnpm"
        launchers = path / "prefix/bin" if globally else cwd / "node_modules/.bin"
        known = set()
        for i, args in enumerate(steps):
            # For the second install, ci and removal, the native implementation
            # is running from the directory being removed or replaced.
            if label == "npm":
                entry = reference_command(npm, args)
            else:
                entry = [BIN / "vnpm"] if i == 0 else [launchers / "vnpm"]
            first = time.time_ns() // 1_000_000
            result = call([*entry, *args, *flags], cwd, env)
            last = time.time_ns() // 1_000_000
            log = raw / f"{label}-{i}"
            tree = normalize_cache(snapshot(path), log, first, last, known=known, pacote=True)
            (log / "stdout").write_bytes(result[1])
            (log / "stderr").write_bytes(result[2])
            if label == "npm":
                results[i] = (*result, tree)
            else:
                equal(args, results.pop(i), (*result, tree))
            if args[0] == "uninstall":
                if root.exists() or any((launchers / key).is_symlink() for key in ("vnpm", "vnpx")):
                    raise AssertionError("stale installation")
                if with_workspaces and os.path.lexists(launchers / "vnpm-arborist"):
                    raise AssertionError("stale Arborist launcher")
            else:
                if not check_inventory(root):
                    raise AssertionError("empty installation")
                count += verify_launchers(npm, root, launchers, cwd, env)
                if with_workspaces:
                    diagnostic += check_diagnostic(npm, root, launchers, base)
                    if i == 1:
                        api_checks += verify_workspaces(npm, root, base)
                if i == 0:
                    moved = path / "moved"
                    if globally:
                        (path / "prefix").rename(moved)
                        moved_env = {k: v.replace(str(path / "prefix"), str(moved)) for k, v in env.items()}
                        count += verify_launchers(npm, moved / "lib/node_modules/vnpm", moved / "bin", cwd, moved_env)
                        projects += verify_projects(npm, moved / "bin", base)
                        if with_workspaces:
                            destination = moved / "lib/node_modules/vnpm"
                            api_checks += verify_workspaces(npm, destination, base)
                            diagnostic += check_diagnostic(npm, destination, moved / "bin", base)
                        moved.rename(path / "prefix")
                    else:
                        cwd.rename(moved)
                        count += verify_launchers(npm, moved / "node_modules/vnpm", moved / "node_modules/.bin", moved, env)
                        projects += verify_projects(npm, moved / "node_modules/.bin", base)
                        if with_workspaces:
                            destination = moved / "node_modules/vnpm"
                            api_checks += verify_workspaces(npm, destination, base)
                            diagnostic += check_diagnostic(npm, destination, moved / "node_modules/.bin", base)
                        moved.rename(cwd)
        shutil.rmtree(path)
    if projects != 2 * 13:
        raise AssertionError(("incomplete relocated workspace tests", globally, projects))
    if with_workspaces:
        if api_checks != 4 * 462 or diagnostic != 6 * 6:
            raise AssertionError(("missing workspace checks", globally, api_checks, diagnostic))
        print(f"Installed API: {api_checks} descriptor comparisons and {diagnostic} Arborist commands passed.")
    return count


def verify_replacement(root, launchers, before, target, stdout, inventories):
    event = "add" if before is None else "remove" if target is None else "change"
    manifest = release.manifest(with_workspaces=bool(target))
    package = {"name": manifest["name"], "version": manifest["version"], "path": str(root)}
    expected = {"from": package, "to": package} if event == "change" else package
    rows = json.loads(stdout)[event]
    if rows.count(expected) != 1:
        raise AssertionError(("missing same-version action", event, expected, rows[:2]))
    active = {} if target is None else manifest["bin"]
    for name in release.manifest(with_workspaces=True)["bin"]:
        path = launchers / name
        if name in active:
            if not path.is_symlink() or path.resolve(strict=True) != root / active[name]:
                raise AssertionError(("wrong launcher", path))
        elif os.path.lexists(path):
            raise AssertionError(("retained launcher", path))
    if target is None:
        if os.path.lexists(root):
            raise AssertionError(("retained package", root))
        return
    if (root / "inventory.json").read_bytes() != inventories[target] or not check_inventory(root):
        raise AssertionError(("installed the wrong edition", target))
    if not target:
        extra = json.loads(inventories[True])["files"].keys() - json.loads(inventories[False])["files"].keys()
        if not extra or os.path.lexists(root / "workspaces") or any(os.path.lexists(root / k) for k in extra):
            raise AssertionError("retained workspace payloads")


def replace_editions(source, base, raw, globally, archives, inventories):
    # Both implementations use the same absolute paths. Keep independent
    # state between commands and compare every intermediate filesystem.
    path = base / "active install"
    flags = ["--ignore-scripts", "--no-audit", "--json"] + (["--global"] if globally else [])
    case = Case([], files={"project/package.json": '{"name":"local-consumer","version":"1.0.0"}\n'},
                env={"UV_THREADPOOL_SIZE": "1"})
    known = {"npm": set(), "vnpm": set()}
    settings = {}
    steps = [(False, None), (True, None), (True, "vnpx"), (True, "vnpm-arborist"),
             (False, None), (True, None), (None, None)]
    before = None
    for i, (target, missing) in enumerate(steps):
        args = (["uninstall", "vnpm"] if target is None else ["install", str(archives[target])]) + flags
        results = {}
        for label in ("npm", "vnpm"):
            saved = base / ("previous-" + label)
            if i == 0:
                path.mkdir()
                settings[label] = fixture(case, path, isolated_env)
            else:
                saved.rename(path)
            cwd, env = settings[label]
            root = (path / "prefix/lib" if globally else cwd) / "node_modules/vnpm"
            launchers = path / "prefix/bin" if globally else cwd / "node_modules/.bin"
            if missing:
                link = launchers / missing
                if not link.is_symlink():
                    raise AssertionError(("missing repair fixture", link))
                link.unlink()
            # From the second step onwards vnpm replaces its own running package.
            command = reference_command(source, args) if label == "npm" else [
                BIN / "vnpm" if i == 0 else launchers / "vnpm"]
            start = time.time_ns() // 1_000_000
            result = call([*command, *args], cwd, env)
            end = time.time_ns() // 1_000_000
            log = raw / f"{label}-{i}"
            tree = normalize_cache(snapshot(path), log, start, end, known=known[label], pacote=True)
            (log / "stdout").write_bytes(result[1])
            (log / "stderr").write_bytes(result[2])
            verify_replacement(root, launchers, before, target, result[1], inventories)
            results[label] = (*result, tree)
            path.rename(saved)
        equal((globally, i, args), results["npm"], results["vnpm"])
        before = target
    return len(steps)


def check_editions(source, docs, base, raw, extended, inventory):
    standard = base / "standard.tgz"
    with tempfile.TemporaryDirectory(dir=base) as stage:
        app = Path(stage) / "app"
        release.stage(app, source, docs)
        release.archive(app, standard)
        release.verify(app, standard)
        inventories = {False: (app / "inventory.json").read_bytes(), True: inventory}
    archives = {False: standard, True: extended}
    count = 0
    for globally, name in [(False, "local"), (True, "global")]:
        with tempfile.TemporaryDirectory(dir=base) as folder:
            count += replace_editions(source, Path(folder), raw / name, globally, archives, inventories)
    if count != 14:
        raise AssertionError(("incomplete edition replacements", count))
    print("Distribution: 14 CLI pairs for edition changes, missing launcher repairs and removal.")


def check_release(*, with_workspaces=False):
    release.require_loopback()
    os.umask(0o022)
    with tempfile.TemporaryDirectory(prefix="vnpm-release-", dir=check_temp_root()) as temp:
        base = Path(temp)
        source, docs = release.prepare(base)
        first = base / "one.tgz"
        hashes = []
        for n, target in enumerate((first, base / "two.tgz")):
            # Both archives and the comparison remain live. Each expanded
            # staging tree is needed only for its own byte and mode checks.
            with tempfile.TemporaryDirectory(dir=base) as stage:
                app = Path(stage) / f"app {n}"
                release.stage(app, source, docs, with_workspaces=with_workspaces)
                size = check_inventory(app)
                inventory = (app / "inventory.json").read_bytes()
                hashes.append(release.archive(app, target))
                release.verify(app, target)
        if hashes[0] != hashes[1] or first.read_bytes() != (base / "two.tgz").read_bytes():
            raise AssertionError(f"non-reproducible package: {hashes}")
        print(f"Distribution: two byte-identical archives with {size} payloads. SHA-256 {hashes[0]}.", flush=True)
        raw = BIN.parent / "release-raw"
        if with_workspaces:
            raw = raw / "workspaces"
        count = exercise(source, first, base, True, raw / "global", with_workspaces=with_workspaces)
        count += exercise(source, first, base, False, raw / "local", with_workspaces=with_workspaces)
        if count != 12 * 17:
            raise AssertionError(("missing installed launcher checks", count))
        print(f"Distribution: 6 install, reinstall, ci and remove pairs match. {count} installed launcher checks passed.")
        if with_workspaces:
            check_editions(source, docs, base, raw / "editions", first, inventory)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--with-workspaces", action="store_true")
    args = parser.parse_args()
    release.isolate()
    targets = release.WORKSPACE_NATIVE if args.with_workspaces else release.NATIVE
    subprocess.run(["lake", "build", *targets], cwd=ROOT, check=True)
    check_release(with_workspaces=args.with_workspaces)
