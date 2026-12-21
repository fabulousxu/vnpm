"""Real timeEnd notifications for standalone install and rollback."""

from dataclasses import replace
from pathlib import Path
import tempfile

from check_arborist_hooks import BYPASS, SHAPES, fixture
from check_arborist_reify import (collect, SIMPLE, EXTRA, INSTALLED, MEMBERS, PINNED, DECLARED, LOCAL,
                                  case, package, archive, Reification)
from check_arborist_rejections import inspect, matrix
from check_arborist_ideal import online
from check_arborist_log import normalizer
from check_install_registry import route
from reference import BIN
from tree_doctor import compare


class Phases(Reification):
    def validate(self):
        super().validate()
        times = self.times
        for cmd in (b"prune", b"reify"):
            key = b"bin:" + cmd + b":script"
            if key in times:
                bound = times.get(b"reify", 0) + (times.get(b"idealTree", 0) if cmd == b"prune" else 0)
                if bound > times[key]:
                    raise AssertionError(("tree beyond script", times))
        if b"reify" in times:
            children = (b"loadTrees", b"diffTrees", b"retireShallow", b"createSparse", b"loadBundles",
                        b"unpack", b"unretire", b"build", b"trash", b"save", b"run:predependencies",
                        b"run:dependencies", b"run:postdependencies")
            if sum(times.get(b"reify:"+label, 0) for label in children) > times[b"reify"]:
                raise AssertionError(("serial reify phases", times))
        if b"build" in times:
            total = sum(times.get(k, 0) for k in [b"build:deps", b"build:links"])
            if not total <= times[b"build"] <= times.get(b"reify:build", self.result.wall):
                raise AssertionError(("build phases", times))
        for label in (b"rollback:createSparse", b"rollback:retireShallow"):
            if b"reify:" + label in times and self.result.status == 0:
                raise AssertionError(("rollback on success", times))
        # These scenarios contain no bundles. Concurrent link operations
        # can overlap, so each child must fit the batch independently.
        for key, ns in times.items():
            if key.startswith(b"reifyNode:") and ns > times.get(b"reify:unpack", self.result.wall):
                raise AssertionError(("unpack child", key, times))
            if key.startswith(b"build:link:") and ns > times.get(b"build:link", self.result.wall):
                raise AssertionError(("bin child", key, times))


def projects():
    return [(SIMPLE, ""), (EXTRA, ""), (DECLARED, ""), (INSTALLED, ""), (MEMBERS, ""), (PINNED, ""),
            (SIMPLE, "--add=../p"), (SIMPLE, "--add=../p --install-links"), (MEMBERS, "--workspaces=b"),
            ({**SIMPLE, "project/p.tgz": archive(package(bin={"p": "bin.js"}))}, "--add=./p.tgz")]


def clocks():
    for cmd in ("reify", "prune"):
        for data, op in projects():
            for mode in ("", "--no-save", "--no-bin-links", "--no-package-lock", "--package-lock-only",
                         "--dry-run", "--update-all", "--no-save --update=p"):
                yield case(cmd, {**data, **LOCAL}, f"--loglevel=info --timing {op} {mode}")
        for shape in SHAPES:
            for output in ("--loglevel=info --timing", "--quiet --timing=always", "--loglevel=info --colors --timing"):
                for flags in ("", BYPASS, "--install-strategy=linked", "--ignore-scripts",
                              "--dry-run", "--package-lock-only"):
                    yield fixture(f"{cmd} {output} {flags}", **shape)
        for data in (SIMPLE, EXTRA):
            for flags in ("", "--no-save", "--no-package-lock", "--package-lock-only", "--dry-run"):
                yield case(cmd, {**data, **LOCAL}, f"--loglevel=info --timing --install-strategy=linked {flags}")


def interrupted():
    for c, status, link, project in matrix():
        if "--foreground-scripts --loglevel=info" in c.args:
            yield replace(c, args=c.args + " --timing"), status, link, project


def uncached(npm, c, a, b):
    lib = npm / "node_modules"
    arb = npm / "workspaces/arborist/lib/arborist"
    build = arb / "build-ideal-tree.js"
    frames = [f"cacheFetch ({lib}/make-fetch-happen/lib/cache/index.js:12:13)",
              f"async fetch ({lib}/make-fetch-happen/lib/fetch.js:98:7)",
              f"async RegistryFetcher.packument ({lib}/pacote/lib/registry.js:90:19)",
              f"async RegistryFetcher.manifest ({lib}/pacote/lib/registry.js:192:23)",
              f"async #fetchManifest ({build}:1497:20)",
              f"async #nodeFromEdge ({build}:1318:19)",
              f"async #buildDepStep ({build}:1155:15)",
              f"async Arborist.buildIdealTree ({build}:192:7)"]
    if c.args.startswith("reify "):
        frames += ["async Promise.all (index 1)", f"async Arborist.reify ({arb}/reify.js:130:5)"]
    else:
        frames.append(f"async Arborist.prune ({build}:1857:5)")
    err = a[2]
    for prefix in (b"<pid> error ", b""):
        block = b"".join(b"\n" + prefix + b"    at " + f.encode() for f in frames) + b" {\n"
        if err.count(block) != 1:
            raise AssertionError((c.args, err, block))
        err = err.replace(block, b" {\n")
    issues = compare((a[0], a[1], err, a[3]), b)
    if issues or a[:2] != (1, b"") or err.count(b"code: 'ENOTCACHED'") != 2:
        raise AssertionError((c.args, issues, a[:3], b[:3]))


def completed(row, root):
    i, c, issues, a, b = row
    prefix = b"\x1b[2m" if "--colors" in c.args else b""
    if issues or a[0] or b[0] or a[2].count(b"timeEnd " + prefix + b"reify <time>s") != 1:
        raise AssertionError((i, c.args, issues, a[:3], b[:3], root))


def check_timing(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="timing-", dir=dest))
    cases = list(clocks())
    updates, local = [], []
    for row in collect(npm, root/"normal", cases, Phases):
        i, c, issues, a, b = row
        if c.files == {**INSTALLED, **LOCAL} and "--update" in c.args:
            uncached(npm, c, a, b)
            updates.append((replace(c, args=c.args.replace(" --offline", "")), route()))
            local.append(replace(c, args=c.args + " --add=../p"))
        else:
            completed(row, root)
    if len(updates) != 4:
        raise AssertionError(updates)
    for row in online(npm, root/"updates", updates, normalizer(npm, Phases)):
        completed(row, root)
    for row in collect(npm, root/"local", local, Phases):
        completed(row, root)
    failures = list(interrupted())
    results = collect(npm, root/"rollback", [row[0] for row in failures], Phases)
    counts = inspect(npm, root, failures, results)
    print(f"Arborist timing: {len(cases)+len(local)} successful, 4 cache misses and {dict(counts)}. Raw results at {root}.")
