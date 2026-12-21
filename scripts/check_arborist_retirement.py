"""Standalone reify and prune. Keep V8-specific diagnostics separate."""

from dataclasses import replace
from pathlib import Path
import shlex
import tempfile

from check_arborist_cli import heap_size, manifest, pkg
from check_arborist_hooks import BYPASS, SHAPES, fixture
from check_arborist_ideal import online
from check_arborist_log import LOG, normalizer, project
from check_arborist_reify import collect, SIMPLE, EXTRA, INSTALLED, MEMBERS, PINNED, DECLARED, LOCAL, case
from check_arborist_rejections import example, FAIL, inspect, matrix
from check_arborist_timing import Phases
from check_cli import Case
from check_install_registry import archive, package, route
from reference import BIN
from tree_doctor import run


def extra_heap(stream, color, *, timed=True):
    # The directory fetcher constructs one additional Arborist to pack a
    # checked directory. Require the real V8 limit at both constructors.
    rows = stream.splitlines(keepends=True)
    pos = [i for i, row in enumerate(rows) if b" packumentCache heap:" in row]
    end = [i for i, row in enumerate(rows) if b"reify:loadBundles <time>s" in row]
    ctor = [i for i, row in enumerate(rows) if b"arborist:ctor <time>s" in row]
    if timed:
        if len(pos) != 1 or len(end) != 1 or len(ctor) != 3 or end[0]+1 != ctor[-1]:
            raise AssertionError((color, stream))
        insert = ctor[-1]
    else:
        # --quiet disables timing. The second constructor appears
        # between the retirement map and the final tree in the log.
        tree = [i for i, row in enumerate(rows) if row == b"<pid> info ArboristNode {\n"]
        if len(pos) != 1 or end or ctor or len(tree) != 1 or rows[tree[0]-1] != b"<pid> silly }\n":
            raise AssertionError(stream)
        insert = tree[0]
    rows.insert(insert, rows[pos[0]])
    return b"".join(rows)


def diagnostics(npm):
    normalize = normalizer(npm, Phases)
    limit = heap_size(npm)

    def convert(c, label, result):
        status, out, err, files = normalize(c, label, result)
        flags = shlex.split(c.args) if isinstance(c.args, str) else c.args
        if label == "lean":
            color = "--colors" in flags
            implicit = "--quiet" not in flags and not any(k.startswith("--loglevel") for k in flags)
            if implicit:
                err = project(err, limit, color)
            if "--install-links" in flags:
                if implicit or "--loglevel=silly" in flags:
                    err = extra_heap(err, color)
                if "--logfile=logs/output.log" in flags:
                    kind, mode, data = files[LOG]
                    files[LOG] = kind, mode, extra_heap(data, False, timed="--quiet" not in flags or "--timing" in flags)
        return status, out, err, files
    return convert


BINNED = {**SIMPLE, **manifest(pkg("q", bin={"foo": "bar", "cmd": "bin"}), "node_modules/q/")}
NESTED = {**SIMPLE, **manifest(pkg("a"), "node_modules/a/"), **manifest(pkg("b"), "node_modules/b/"),
          **manifest(pkg("x"), "node_modules/a/node_modules/x/")}
STYLES = ("--loglevel=silly", "--loglevel=silly --colors", "--loglevel=verbose",
          "--quiet --logfile=logs/output.log", "", "--colors --logfile=logs/output.log",
          "--quiet --logfile=logs/output.log --timing")


def projects():
    return [(SIMPLE, ""), (EXTRA, ""), (DECLARED, ""), (INSTALLED, ""), (MEMBERS, ""), (PINNED, ""),
            (SIMPLE, "--add=../p"), (SIMPLE, "--add=../p --install-links"), (SIMPLE, "--package-lock-only"),
            (SIMPLE, "--dry-run"), (EXTRA, "--dry-run --save"), (MEMBERS, "--workspaces=b"),
            ({**SIMPLE, "project/p.tgz": archive(package(bin={"p": "bin.js"}))}, "--add=./p.tgz"),
            (INSTALLED, "--rm=p"), (SIMPLE, "--no-bin-links"), (EXTRA, "--no-save"),
            (EXTRA, "--no-package-lock")]


def local():
    for cmd in ("reify", "prune"):
        for data, opt in projects():
            yield case(cmd, {**data, **LOCAL}, opt + " --loglevel=silly")
        for shape in SHAPES:
            for flags in ("", BYPASS, "--install-strategy=linked", "--ignore-scripts", "--dry-run"):
                yield fixture(f"{cmd} {flags} --loglevel=silly", **shape)
        for style in STYLES:
            for flags in ("", "--install-strategy=linked", "--no-save"):
                yield example(f"{cmd} {style} {flags}", FAIL, "install", dependency="optionalDependencies")
            for data, opt in [(EXTRA, ""), (INSTALLED, "--rm=p"), (EXTRA, "--add=../q"),
                              (EXTRA, "--add=../q --install-links"), (BINNED, ""), (NESTED, ""),
                              ({**SIMPLE, "project/p.tgz": archive(package(deprecated="old"))}, "--add=./p.tgz")]:
                yield case(cmd, {**data, **LOCAL}, opt + " " + style)


def websites():
    for cmd in ("reify", "prune"):
        for style in STYLES:
            for data in (SIMPLE, EXTRA):
                for target in (package(), package(deprecated="old")):
                    yield Case(f"{cmd} --add=p --no-audit --ignore-scripts {style}", files=data), route(target)


def failures():
    for c, status, retained, root in matrix():
        level = "--foreground-scripts --loglevel=info"
        if level in c.args:
            for flag in (" --loglevel=silly", ""):
                yield replace(c, args=c.args.replace(level, "--foreground-scripts" + flag)), status, retained, root


def unsafe(npm, root):
    n = 0
    for cmd in ("reify", "prune"):
        for mode in ("link", "directory", "file"):
            path = "project/node_modules/.bin"
            data = {**BINNED, "external/foo": "unchanged"}
            links = {}
            if mode == "link":
                links[path] = "../../external"
            elif mode == "directory":
                data[path + "/foo/keep"] = "unchanged"
            else:
                data[path] = "occupied"
            trial = case(cmd, data, "--quiet", links=links)
            with tempfile.TemporaryDirectory(dir=npm.parent) as td:
                before = run(trial, Path(td) / "trial", ["/usr/bin/true"])
                after = run(trial, Path(td) / "trial", [BIN / "vnpm-arborist"])
                before.archive(root / cmd / mode / "before")
                after.archive(root / cmd / mode / "after")
                if before.status or after.status != 1 or after.out or not after.err or before.files != after.files:
                    raise AssertionError((cmd, mode, after, root))
            n += 1
    return n


def check_retirement(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="retirement-", dir=dest))
    normalize = diagnostics(npm)
    local_cases, web_cases = list(local()), list(websites())
    results = collect(npm, root/"local", local_cases, normalize=normalize)
    results += online(npm, root/"web", web_cases, normalize)
    for i, c, issues, a, b in results:
        if issues or a[0] or b[0]:
            raise AssertionError((i, c.args, issues, a[0], b[0], root))
        if c.files.get("project/node_modules/q/package.json") == BINNED["project/node_modules/q/package.json"]:
            if b[3].get("project/node_modules/.bin") != ("dir",):
                raise AssertionError((i, c.args, b[3], root))
    failed = list(failures())
    observed = collect(npm, root/"interrupted", [row[0] for row in failed], normalize=normalize)
    checks = inspect(npm, root, failed, observed)
    print(f"Arborist retirement: {len(local_cases)} file and {len(web_cases)} registry cases. "
          f"Script failures {dict(checks)}, {unsafe(npm, root)} unsafe paths refused. Raw results at {root}.")
