"""Standalone reify/prune and bin-level preview saves.

Keep the upstream CLI, including Arborist's second meta.save() and the
failure after printing a tree when a lock-only dry-run has no diff.
"""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
import os
from pathlib import Path
import re
import tempfile

from check_arborist_cli import manifest, pkg
from check_arborist_ideal import DECLARED, EXTRA, INSTALLED, LOCAL, MEMBERS, PINNED, SIMPLE
from check_arborist_log import Transfer, normalizer
from check_cli import Case, worker_count
from check_fetch import normalize_cache
from check_install_cli import sample, with_lock
from check_install_registry import archive, package
from check_ls import files
from reference import BIN
from tree_doctor import compare, pair, run


def case(cmd, data, flags="", **kw):
    return Case(f"{cmd} --no-audit --offline --ignore-scripts {flags}",
                files=data, env={"UV_THREADPOOL_SIZE": "1"}, **kw)


def samples():
    for cmd in ("reify", "prune"):
        for data in (SIMPLE, EXTRA, DECLARED, INSTALLED, MEMBERS, PINNED):
            for flags in ("", "--save", "--dry-run", "--dry-run --save", "--no-save", "--package-lock-only"):
                for change in ("", "--add=../p", "--add=../p --install-links", "--rm=p"):
                    yield case(cmd, {**data, **LOCAL}, f"--loglevel=info {change} {flags}")


def projects():
    app, local, linked, lock = sample()
    basic = files({"": app, "x": local})
    use = files({"": linked, "x": local})
    locked = with_lock(use, lock)
    dirty = {**locked, **manifest(pkg("unused"), "node_modules/unused/"),
             "project/node_modules/.cache/keep": "untouched"}
    for data in (basic, use, locked, dirty):
        for op in ("--add=./x", "--rm=x", "--update=x", "--update-all", "--add=./x --rm=unused",
                   "--add=./x --update=x", "--add=./x --save-type=optional", "--add=./x --save-type=peer",
                   "--add=./x --save-type=dev --save-bundle", "--add=./x --save-type=peerOptional"):
            for mode in ("", "--no-package-lock", "--no-save", "--dry-run --colors", "--package-lock-only"):
                yield data, f"{op} {mode}", {}
    for flags in ("--add=./x", "--add=./x --save", "--rm=x", "--no-package-lock", "--no-save",
                  "--package-lock-only", "--update-all", "--dry-run", "--dry-run --save",
                  "--add=./x --no-format-package-lock", "--add=./x --dry-run --save"):
        yield dirty, flags, {"links": {"project/node_modules/x": "../x"}}
        yield locked, flags, {"executable": ("project/package.json",)}
        yield basic, flags, {}
    for field in ("dependencies", "optionalDependencies", "devDependencies", "peerDependencies"):
        project = files({"": {**app, field: {"x": "file:x"}}, "x": local})
        for omit in ("dev", "peer", "optional"):
            for mode in ("--dry-run", "--save", "--package-lock-only"):
                yield project, f"--omit={omit} {mode}", {}
    for flags in ("-w=a", "-w=a -w=b", "--workspaces-enabled=false", "--workspaces=b --include-workspace-root"):
        for op in ("", "--add=./pkgs/a", "--rm=a"):
            for mode in ("", "--dry-run", "--no-save", "--package-lock-only"):
                yield MEMBERS, f"{op} {flags} {mode}", {}
    for flags in ("", "--dry-run", "--save", "--no-save", "--no-bin-links", "--no-package-lock",
                  "--no-format-package-lock", "--package-lock-only", "--install-strategy=nested"):
        data = {**SIMPLE, "project/p.tgz": archive(package(bin={"p": "bin.js"}))}
        yield data, f"--add=./p.tgz {flags}", {}
        yield {}, flags, {}
    for flags in ("--add=../p --add=../q", "--add=../q --add=../p", "--add=../p --rm=q",
                  "--add=../p --add=../q --install-links"):
        for mode in ("--save", "--dry-run", "--dry-run --save", "--dry-run --save --colors"):
            yield {**EXTRA, **LOCAL}, f"{flags} {mode}", {}


def extended():
    for cmd in ("reify", "prune"):
        for data, options, kw in projects():
            yield case(cmd, data, f"--loglevel=info {options}", **kw)


class Reification(Transfer):
    archive = re.compile(rb"(?m)^<pid> (?:\x1b\[35m)?http(?:\x1b\[39m)? cache "
                         rb"[^\n ]+@(?:file:/|https?://)[^\n]+ (0|[1-9]\d*)ms \(cache hit\)$")
    patterns = (*Transfer.patterns, archive)


def collect(npm, root, tests, measured=Reification, normalize=None):
    if normalize is None:
        normalize = normalizer(npm, measured)

    def one(item):
        i, case = item
        dest = root / str(i)
        observations = []
        for label, result in zip(("js", "lean"), pair(npm, case, dest), strict=True):
            status, out, err, snapshot = normalize(case, label, result)
            if any("/_cacache/index-v5/" in k for k in snapshot):
                snapshot = normalize_cache(snapshot, dest / label / "index",
                                           result.start // 10**6, result.end // 10**6, pacote=True, audit=True)
            observations.append((status, out, err, snapshot))
        return i, case, compare(*observations), *observations

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return list(pool.map(one, enumerate(tests)))


def booleans():
    for cmd in ("reify", "prune"):
        for flag in ("dry-run", "package-lock-only", "ignore-scripts", "bin-links"):
            for raw in ("", "0", "1", "no", "true", "null", "false"):
                flags = f"--loglevel=info --add=../p --{flag}={raw}"
                data = {**EXTRA, **LOCAL}
                if flag == "ignore-scripts":
                    # Controlled root markers only, no third-party commands.
                    data.update(manifest(pkg("app", scripts={"dependencies": "echo controlled > observed"})))
                yield Case(f"{cmd} --no-audit --offline {flags}", files=data, env={"UV_THREADPOOL_SIZE": "1"})
        for mode in ("--quiet", "--loglevel=error", "--loglevel=notice", "--loglevel=silent",
                     "--loglevel=verbose", "--loglevel=info --colors"):
            for flags in ("--dry-run --save", "--no-save", "--package-lock-only", "--no-package-lock"):
                yield case(cmd, {**EXTRA, **LOCAL}, f"--add=../p {flags} {mode}")


def lock_previews(npm, root):
    def missing(cmd, js):
        heading = b"TypeError: Cannot read properties of null (reading 'location')\n"
        body = heading
        if js:
            script = npm / "workspaces/arborist/bin" / f"{cmd}.js"
            dep = npm / "node_modules/treeverse/lib"
            body += (f"    at visit ({script}:11:13)\n"
                     f"    at visitNode ({dep}/depth-descent.js:58:25)\n"
                     f"    at next ({dep}/depth-descent.js:44:19)\n"
                     f"    at depth ({dep}/depth-descent.js:83:10)\n"
                     f"    at depth ({dep}/depth.js:27:12)\n"
                     f"    at printDiff ({script}:8:3)\n"
                     f"    at {script}:41:9\n").encode()
        return b"".join(b"<pid> error " + line for line in body.splitlines(keepends=True)) + body

    tests = [case(cmd, data, f"--dry-run --package-lock-only {op} {flags}")
             for cmd in ("reify", "prune")
             for data in (SIMPLE, EXTRA, DECLARED, MEMBERS)
             for op in ("", "--rm=p")
             for flags in ("--loglevel=info", "--quiet", "--quiet --save", "--loglevel=silent")]
    for _, c, _, a, b in collect(npm, root, tests):
        if a[:2] != (1, b"") or b[:2] != (1, b"") or a[3] != b[3]:
            raise AssertionError((c, a, b))
        if "--loglevel=silent" in c.args:
            if a[2] or b[2]:
                raise AssertionError((c, a[2], b[2]))
        else:
            js, lean = (missing(c.args.split()[0], flag) for flag in (True, False))
            if not a[2].endswith(js) or not b[2].endswith(lean) or a[2][:-len(js)] != b[2][:-len(lean)]:
                raise AssertionError((c, a[2], b[2], root))
    return len(tests)


def guards(npm, root):
    count = 0
    for cmd in ("reify", "prune"):
        for strategy in ("linked", "hoisted"):
            hidden = strategy == "hoisted"
            target = "project/" + ("node_modules/.package-lock.json" if hidden else "package-lock.json")
            args = f"{cmd} --offline --no-audit --quiet --ignore-scripts --dry-run --save --install-strategy={strategy}"
            for mode in ("symlink", "directory", "hardlink", "parent"):
                data = {**EXTRA, "outside": "immutable"}
                item = Case(args, files=data)
                setup = None
                if mode == "symlink":
                    item = replace(item, links={target: "../../outside" if hidden else "../outside"})
                elif mode == "directory":
                    item = replace(item, dirs=(target,))
                elif mode == "hardlink":
                    setup = lambda path: os.link(path/"outside", path/target)
                elif hidden:
                    item = replace(item, files={**SIMPLE, "foreign/marker": "keep"},
                                   links={"project/node_modules": "../foreign"})
                else:
                    item = replace(item, args=args+" ../alias", links={"alias": "project"})
                with tempfile.TemporaryDirectory(dir=npm.parent) as td:
                    place = Path(td)/"fixture"
                    cli = [BIN/"vnpm-arborist"]
                    before = run(replace(item, args="version"), place, cli, setup=setup)
                    result = run(item, place, cli, setup=setup)
                    dest = root / f"guard-{count}"
                    before.archive(dest / "before")
                    result.archive(dest / "after")
                    if before.status or result.status != 1 or not result.err or result.out or before.files != result.files:
                        raise AssertionError((item, result, dest))
                count += 1
    return count


def check_reify(npm):
    base = BIN.parent / "arborist-raw"
    base.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="reify-", dir=base))
    tests = [*samples(), *extended(), *booleans()]
    for i, c, issues, a, b in collect(npm, root, tests):
        if issues or a[0] or b[0]:
            raise AssertionError((i, c, issues, a[0], b[0], root))
    failures = lock_previews(npm, root / "missing-diff")
    denied = guards(npm, root)
    print(f"Arborist reify/prune: {len(tests)} CLI matches, {failures} missing diffs "
          f"and {denied} separate file safeguards checked. Raw results at {root}.")
