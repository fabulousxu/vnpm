"""workspaces/arborist/bin/{index,actual,virtual}.js and lib/printable.js.

Keep the unmodified processes' byte streams, statuses, complete filesystem
snapshots and PID/time observations in .lake/build/arborist-raw.
"""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from check_cli import Case, worker_count
from reference import BIN, isolated_env
from test_ports import guard
from tree_doctor import run
from tree_doctor import Measured, pair, compare


def pkg(name, **extra):
    return {"name": name, "version": "1.0.0", **extra}


def manifest(data, loc=""):
    return {"project/" + loc + "package.json": json.dumps(data)}


ROOT = pkg("app", license="MIT", dependencies={"foo": "^1", "bar": "^1", "missing": "*"},
           devDependencies={"baz": "*"})
LEAVES = {"foo": pkg("foo", dependencies={"bar": "*"}), "bar": pkg("bar", version="2.0.0"),
          "baz": pkg("baz"), "extra": pkg("spare")}
SIMPLE = manifest(pkg("demo", license="MIT", funding="https://example.invalid/f"))
TREE = manifest(ROOT)
for name, data in LEAVES.items():
    TREE.update(manifest(data, "node_modules/" + name + "/"))
PACKAGES = {"": ROOT, **{"node_modules/"+name: {**data, "resolved": "https://registry.invalid/"+name}
                         for name, data in LEAVES.items()}}
DOC = {"name": "app", "version": "1.0.0", "lockfileVersion": 3,
       "requires": True, "packages": PACKAGES}
LOCK = {"project/package-lock.json": json.dumps(DOC)}
WORK = {**manifest(pkg("demo", workspaces=["pkgs/*"])),
        **manifest(pkg("p", dependencies={"q": "*"}), "pkgs/a/"),
        **manifest(pkg("q"), "node_modules/q/")}
LINKS = {"project/node_modules/p": "../pkgs/a"}
HIDDEN = {"project/node_modules/.package-lock.json": json.dumps({
    **DOC, "packages": {k: v for k, v in PACKAGES.items() if k}})}


def actual_trees():
    yield {}, {}
    yield {"project/package.json": "{"}, {}
    yield manifest({}), {}
    yield SIMPLE, {}
    yield TREE, {}
    yield {**TREE, **LOCK}, {}
    yield {**TREE, **HIDDEN}, {}
    yield {**TREE, **manifest({**ROOT, "overrides": {"foo": {"bar": "2.0.0"}}})}, {}
    yield {**TREE, **manifest({**ROOT, "bundleDependencies": ["foo"]})}, {}
    yield {**TREE, **manifest(pkg("foo", peerDependencies={"bar": "^1", "missing": "*"},
                                 peerDependenciesMeta={"missing": {"optional": True}}),
                              "node_modules/foo/")}, {}
    yield {**TREE, **manifest(pkg("foo", dependencies={"bar": "*"}, bundleDependencies=["bar"]),
                              "node_modules/foo/"),
           **manifest(pkg("bar"), "node_modules/foo/node_modules/bar/")}, {}
    yield {**TREE, **manifest(pkg("foo", dependencies={"cycle": "1"}), "node_modules/foo/"),
           **manifest(pkg("cycle", dependencies={"foo": "1"}), "node_modules/foo/node_modules/cycle/")}, {}
    yield {**manifest(pkg("app", dependencies={"@org/a": "1.x", "alias": "npm:real@1"})),
           **manifest(pkg("@org/a"), "node_modules/@org/a/"), **manifest(pkg("real"), "node_modules/alias/")}, {}
    yield WORK, LINKS
    yield WORK, {}
    yield {**manifest(pkg("app", dependencies={"foo": "file:../foo"})),
           "foo/package.json": json.dumps(pkg("foo"))}, {"project/node_modules/foo": "../../foo"}
    yield {**manifest(pkg("app", dependencies={"a": "file:packages/a", "b": "file:packages/a"})),
           **manifest(pkg("a"), "packages/a/")}, {
               "project/node_modules/a": "../packages/a", "project/node_modules/b": "../packages/a"}
    yield {**manifest(pkg("app", dependencies={"a": "file:."}))}, {"project/node_modules/a": ".."}
    yield {**TREE, **manifest(pkg("app", dependencies={"foo": "*"}, optionalDependencies={"baz": "1"}))}, {}
    yield {**manifest(pkg("app", dependencies={"p": "*"})),
           "project/node_modules/p/package.json": "{"}, {}
    yield {**TREE, "project/yarn.lock": "# yarn lockfile v1\n"}, {}
    yield {**manifest(pkg("a", dependencies={"k": "^1"})),
           "project/node_modules/k/package.json": "{}"}, {}


def virtual_trees():
    yield LOCK
    yield {**TREE, **LOCK}
    yield {**LOCK, **SIMPLE}
    yield {"project/package-lock.json": "{}"}
    for version in (1, 2, 3, 4):
        yield {"project/package-lock.json": json.dumps({
            **DOC, "lockfileVersion": version,
            "packages": {"": ROOT, "node_modules/foo": {"version": "1.0.0", "dev": True},
                         "node_modules/bar": {"version": "1.0.0", "optional": True}}}, indent=4)}
    yield {"project/package-lock.json": json.dumps({
        "name": "solo", "version": "3.0.0", "lockfileVersion": 1,
        "dependencies": {"foo": {"version": "1.0.0"}}})}
    yield {"project/package-lock.json": json.dumps({"lockfileVersion": 3, "packages": {
        "": pkg("demo", workspaces=["pkgs/*"]), "pkgs/a": pkg("p"),
        "node_modules/p": {"link": True, "resolved": "pkgs/a"}}})}


def cases():
    for args in ("", "--help", "help", "help --loglevel=silent", "help extra", "version", "--version",
                 "--command=version", "exit", "bogus", "--quiet", "unknown --no-timing", "v",
                 "help --logfile=events", "version --logfile=events"):
        yield Case(args, files=SIMPLE)
    for cmd, files in (("actual", TREE), ("virtual", LOCK)):
        for level in ("verbose", "info", "http", "notice", "warn", "error", "silent", "unknown"):
            for flags in ("", " --colors --timing", " --timing=always", " --timing=always --colors"):
                yield Case(f"{cmd} --loglevel={level}{flags}", files=files)
        for flags in ("--quiet", "--no-color", "--before=2024-01-02", "--colors --before=2024-01-02",
                      "--legacy-peer-deps", "--global-style", "--dry-run", "--force-actual", "-f",
                      "--cache=~/other", "--add=foo --rm=baz --update=foo --update=bar",
                      "--update-all", "--omit=dev --omit=peer", "--workspaces=a --workspaces=b",
                      "--install-links", "--foo=bar --foo=x --foo=false", "--foo=1 --bar",
                      "--prefer-dedupe", "--save --saveHidden", "--no-save --no-saveHidden"):
            yield Case(f"{cmd} --loglevel=info {flags}", files=files)
        for key in ("add", "rm", "omit", "update", "workspaces"):
            yield Case(f"{cmd} --loglevel=info . x --no-{key}=dev", files=files)
            yield Case(f"{cmd} --loglevel=info . --no-{key} --colors x", files=files)
        yield Case(f"{cmd} --loglevel=info . x -- y", files=files)
        for flags in (f"--command={cmd} .", f"{cmd} --path=.", f"--path=. {cmd}",
                      f"{cmd} ../project", f"{cmd} --color=true"):
            yield Case(f"{flags} --loglevel=info", files=files)
    for files, links in actual_trees():
        for flags in ("--quiet", "--loglevel=info", "--loglevel=info --legacy-peer-deps", "--quiet --save",
                      "--quiet --saveHidden", "--quiet --save --save-hidden", "--quiet --forceActual --save",
                      "--loglevel=info --global"):
            yield Case(f"actual {flags}", files=files, links=links)
    for files in virtual_trees():
        for flags in ("--quiet", "--loglevel=info", "--loglevel=info --legacy-peer-deps", "--quiet --save",
                      "--quiet --saveHidden", "--quiet --save --save-hidden", "--loglevel=info --global"):
            yield Case(f"virtual {flags}", files=files)
    for files in (SIMPLE, {}, {"project/package-lock.json": "{"},
                  {"project/package-lock.json": '{"lockfileVersion":5}'}):
        yield Case("virtual --loglevel=silent", files=files)
    yield Case("actual missing --loglevel=silent", files=SIMPLE)


def collect(npm, dest, samples):
    def one(pairing):
        i, case = pairing
        a, b = pair(npm, case, dest / str(i))
        expected, actual = Measured(a).normalize(), Measured(b).normalize()
        return i, case, compare(expected, actual), expected, actual

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return list(pool.map(one, enumerate(samples)))


def yarn_trees():
    from check_save_order import LOCATIONS, child_project
    for dirs in LOCATIONS:
        for order in (dirs, dirs[::-1]):
            for mode in ("distinct", "reverse", "shared"):
                data = child_project(order, mode)
                links = {}
                pkgs = {"": json.loads(data["project/package.json"])}
                for i, path in enumerate(order):
                    owner = f"p{i}"
                    pkgs[owner] = json.loads(data[f"project/{owner}/package.json"])
                    pkgs["node_modules/" + owner] = {"resolved": owner, "link": True}
                    links["project/node_modules/" + owner] = "../" + owner
                    target = "members/" + ("common" if mode == "shared" else path)
                    pkgs[target] = json.loads(data[f"project/{target}/package.json"])
                    if mode == "shared" and i:
                        continue
                    loc = (f"{owner}/" if i else "") + "node_modules/child"
                    pkgs[loc] = {"resolved": target, "link": True}
                    links["project/" + loc] = ("../../" if i else "../") + target
                lock = {"name": "app", "version": "1.0.0", "lockfileVersion": 3,
                        "requires": True, "packages": pkgs}
                yield Case("actual --quiet --save", files=data, links=links, env={"UV_THREADPOOL_SIZE": "1"})
                data = {**data, "project/package-lock.json": json.dumps(lock, indent=2) + "\n"}
                yield Case("virtual --quiet --save", files=data, env={"UV_THREADPOOL_SIZE": "1"})


def check_yarn_trees(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="yarn-", dir=dest))
    tests = collect(npm, root, list(yarn_trees()))
    for i, case, issues, expected, actual in tests:
        if issues:
            raise AssertionError((i, case, issues, root))
        for result in (expected, actual):
            record = result[3]["project/yarn.lock"]
            if result[0] or record[0] != "file" or b'"child@file:../members/' not in record[2]:
                raise AssertionError(("missing Yarn save", i, case, result, root))
    print(f"Yarn tree saves: {len(tests)} matches. Raw outputs at {root}.")


def check_arborist_cli(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="trees-", dir=dest))
    tests = collect(npm, root, list(cases()))
    for i, case, issues, _, _ in tests:
        if issues:
            raise AssertionError((i, case, issues, root))
    logs = check_logs(npm, root)
    errors = check_failures(npm, root)
    guards = check_guards(npm, root)
    print(f"Arborist CLI: {len(tests)} matches (PID and monotonic durations verified). "
          f"{logs} V8 log differences, {errors} failures and {guards} write guards checked independently. "
          f"Raw outputs at {root}.")


def logfile_cases():
    for cmd, files in (("actual", SIMPLE), ("actual", TREE), ("virtual", LOCK)):
        for extra in ("", " --colors", " --no-timing", " --timing=always", " --loglevel=silly",
                      " . x -- y --loglevel=info"):
            yield Case(cmd + extra, files=files), True, None
        for flags in ("", " --loglevel=info --colors", " --timing=always --loglevel=silent",
                      " --quiet", " --timing=always --quiet --colors"):
            for path, initial in (("trace", {}), ("trace", {"project/trace": "existing\n"}),
                                  ("logs/nested/trace", {})):
                yield Case(cmd + flags + " --logfile=" + path, files={**files, **initial}), not flags, "project/"+path
        for flags in ("--quiet --logs", "--loglevel=silent --logfile=true", "--loglevel=info --logfile="):
            yield Case(f"{cmd} {flags}", files=files), False, "auto"


def log_key(key, result):
    if key != "auto":
        return key
    found = [rel for rel in result.files if rel.startswith("project/arb-log-")]
    if len(found) != 1:
        raise AssertionError(found)
    stamp = datetime.strptime(found[0], "project/arb-log-%Y-%m-%dT%H_%M_%S_%fZ.log").replace(tzinfo=timezone.utc)
    ms = int(stamp.timestamp()) * 1000 + stamp.microsecond // 1000
    if not result.start // 10**6 <= ms <= result.end // 10**6:
        raise AssertionError((found, ms, result.start, result.end))
    if not re.fullmatch(r"project/arb-log-\d{4}-\d\d-\d\dT\d\d_\d\d_\d\d_\d{3}Z\.log", found[0]):
        raise AssertionError(found)
    return found[0]


def expected_heap(data, limit, color):
    # Predict the single JS-only heap announcement at the precise constructor
    # position. Check both complete streams independently of the raw comparison.
    level = b"\x1b[35msilly\x1b[39m" if color else b"silly"
    info = b"\x1b[35minfo\x1b[39m" if color else b"info"
    header = b"<pid> " + info + b" }\n"
    before, split, after = data.partition(header)
    if not split or b"silly packumentCache" in data:
        raise AssertionError(data)
    size = limit // 4
    body = f" packumentCache heap:{limit} maxSize:{size} maxEntrySize:{size // 2}\n".encode()
    return before + split + b"<pid> " + level + body + after


def heap_size(npm):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        limit = int(subprocess.check_output(guard([], ["node", "--no-global-search-paths", "-e",
            "console.log(require('node:v8').getHeapStatistics().heap_size_limit)"]),
            cwd=npm, env=isolated_env(Path(td)), timeout=40))
    if limit <= 0:
        raise AssertionError(limit)
    return limit


def check_logs(npm, dest):
    limit = heap_size(npm)

    def one(item):
        i, (case, console, log) = item
        a, b = pair(npm, case, dest / f"log-{i}")
        if a.status or b.status:
            raise AssertionError((case, a.err, b.err))
        outputs = []
        for result in (a, b):
            key = log_key(log, result)
            status, out, err, files = Measured(result).normalize([key] if key else [])
            if key:
                tag, mode, content = files.pop(key)
                if result is b:
                    content = expected_heap(content, limit, False)
                files[log] = tag, mode, content
            if result is b and console:
                err = expected_heap(err, limit, "--colors" in case.args)
            outputs.append((status, out, err, files))
        issues = compare(*outputs)
        if issues:
            raise AssertionError((i, case, issues))
        return i

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        return len(list(pool.map(one, enumerate(logfile_cases()))))


def check_failures(npm, dest):
    count = 0
    for cmd, path in (("actual", "missing"), ("virtual", ".")):
        for level in ("warn", "error", "notice"):
            case = Case(f"{cmd} {path} --loglevel={level}", files=SIMPLE)
            a, b = pair(npm, case, dest / f"missing-{count}")
            if (a.status, b.status, a.out, b.out, a.files) != (1, 1, b"", b"", b.files):
                raise AssertionError((case, a, b))
            if cmd == "actual":
                p = a.root / "project/missing"
                title = f"Error: ENOENT: no such file or directory, lstat '{p}'"
                details = f"  errno: -2,\n  code: 'ENOENT',\n  syscall: 'lstat',\n  path: '{p}'"
                trace = ("\n    at async lstat (node:internal/fs/promises:1734:18)"
                         f"\n    at async #loadActual ({npm}/workspaces/arborist/lib/arborist/load-actual.js:119:15)")
            else:
                title = "Error: loadVirtual requires existing package-lock.json file"
                details = "  code: 'ENOLOCK'"
                trace = f"\n    at Arborist.loadVirtual ({npm}/workspaces/arborist/lib/arborist/load-virtual.js:42:18)"
            for proc, stack in ((a, trace), (b, "")):
                body = title + stack + " {\n" + details + "\n}\n"
                log = "".join(f"{proc.pid} error {line}\n" for line in body.splitlines())
                dangling = f"{proc.pid} error timeError Dangling timer: bin:{cmd}:script\n"
                if proc.err != (log + body + dangling).encode():
                    raise AssertionError((case, proc.err, log, body))
            count += 1
    for cmd in ("actual", "virtual"):
        for flag, message in (("--global --workspaces=p", "Error: Cannot operate on workspaces in global mode"),
                              ("--lockfile-version=2", "TypeError: Invalid lockfileVersion config: 2"),
                              ("--lockfileVersion=3", "TypeError: Invalid lockfileVersion config: 3"),
                              ("--registry=true", "TypeError: registry.replace is not a function")):
            case = Case(f"{cmd} --quiet {flag}", files=SIMPLE)
            a, b = pair(npm, case, dest / f"ctor-{count}")
            if (a.status, b.status, a.out, b.out, a.files) != (1, 1, b"", b"", b.files):
                raise AssertionError((case, a, b))
            for proc in (a, b):
                names = (f"bin:{cmd}:init", f"bin:{cmd}:script", "arborist:ctor")
                errors = "".join(f"{proc.pid} error timeError Dangling timer: {timer}\n" for timer in names)
                if proc is b:
                    if b.err != (errors + message + "\n").encode():
                        raise AssertionError((case, b.err))
                elif not a.err.startswith(errors.encode()) or ("\n"+message+"\n").encode() not in a.err:
                    raise AssertionError((case, a.err))
            count += 1
    for flag in ("--save", "--save-hidden", "--save --save-hidden"):
        case = Case("actual --quiet --global " + flag, files=TREE)
        a, b = pair(npm, case, dest / f"global-{count}")
        if (a.status, b.status, a.out, b.out, a.files) != (1, 1, b"", b"", b.files):
            raise AssertionError((case, a, b))
        message = b"Error: Global trees have no lock metadata to save\n"
        if b.err != f"{b.pid} error ".encode() + message + message or b"TypeError: Cannot" not in a.err:
            raise AssertionError((case, a.err, b.err))
        count += 1
    return count


def check_guards(npm, dest):
    count = 0
    for request, target in (("actual --quiet --logfile=trace", "trace"),
                         ("actual --quiet --save", "package-lock.json"),
                         ("actual --quiet --save-hidden", "node_modules/.package-lock.json")):
        for mode in ("file", "parent", "dir", "hardlink"):
            args, setup = request, None
            file = "project/" + target
            links = {file: str("../" * target.count("/") + "../outside")}
            files = {**TREE, "outside": "{}\n"}
            dirs = ()
            if mode == "hardlink":
                links = {}
                setup = lambda path: os.link(path / "outside", path / file)
            elif mode == "dir":
                links, dirs = {}, (file,)
            elif mode == "parent":
                if "/" not in target:
                    if target == "trace":
                        args = args.replace("=trace", "=logs/trace")
                        links = {"project/logs": "../foreign"}
                        dirs = ("foreign",)
                    else:
                        args += " ../other"
                        links = {"other": "project"}
                else:
                    links = {"project/node_modules": "../foreign"}
                    files = {**SIMPLE, "foreign/marker": "unchanged"}
            case = Case(args, files=files, links=links, dirs=dirs)
            with tempfile.TemporaryDirectory(dir=npm.parent) as td:
                place = Path(td) / "fixture"
                before = run(Case(["version"], files=files, links=links, dirs=dirs), place, [BIN/"vnpm-arborist"], setup=setup)
                result = run(case, place, [BIN/"vnpm-arborist"], setup=setup)
                result.archive(dest / f"guard-{count}")
                if result.status != 1 or not result.err or result.out or before.status or before.files != result.files:
                    raise AssertionError((case, result))
            count += 1
    return count
