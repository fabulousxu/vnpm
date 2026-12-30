"""Fatal peer conflicts from Arborist and npm's explain-eresolve.js.

Raw invocations, reports and debug logs are retained. Dedicated debug cases
account separately for npm's JavaScript stack, fetch tracing and timers.
"""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import shutil
import tempfile
from urllib.parse import unquote

from check_archive import package_bytes
from check_cli import Case, fixture, snapshot, worker_count
from check_fetch import normalize_cache
from check_ideal import package
from check_trace import STAMP, execute
from mock_registry import Registry, Reply, compare_results
from reference import BIN, isolated_env, reference_command


def project(dep="host", plugin="plugin", root_id=True, section="dependencies", peer="^2",
            bundle=False, optional=False):
    info = {"name": plugin, "version": "1.0.0", "peerDependencies": {dep: peer}}
    if optional:
        info["peerDependenciesMeta"] = {dep: {"optional": True}}
    root = {"name": "garden", "version": "3.4.5"} if root_id else {}
    root["dependencies"] = {plugin: "file:plugin.tgz"}
    root.setdefault(section, {})[dep] = "file:host.tgz"
    if bundle:
        root["bundleDependencies"] = [dep]
    return {"project/package.json": json.dumps(root), "project/plugin.tgz": package_bytes(info),
            "project/host.tgz": package_bytes({"name": dep, "version": "1.1.0"})}


def cases():
    flags = ["install", "--no-fund", "--no-audit", "--ignore-scripts"]
    for options in ({}, {"root_id": False}, {"dep": "@garden/host", "plugin": "@scope/plugin"},
                    {"section": "devDependencies"}, {"section": "optionalDependencies"},
                    {"bundle": True}, {"peer": "2.x || ^3.0.0-beta.1"}):
        data = project(**options)
        for args, mode in [
                (["--json"], "absent"), ([], "present"), (["--dry-run", "--json"], "absent"),
                (["--json", "--strict-peer-deps", "--color=always"], "present"),
                (["--json", "--silent"], "present"), (["--json", "--loglevel=error"], "absent"),
                (["--json", "--package-lock-only"], "present"), (["--json", "--logs-max=1"], "debug"),
                (["--json", "--logs-dir=../reports"], "custom"),
                (["--json", "--logs-dir=package.json"], "file")]:
            dirs = ("cache/_logs",) if mode == "present" else ("reports",) if mode == "custom" else ()
            yield Case(flags + args, files=data, dirs=dirs, env={"UV_THREADPOOL_SIZE": "1"}), mode, "ERESOLVE"
    for optional, args, code in [(True, [], "ENOTCACHED"), (False, ["--force"], "ENOTCACHED"),
                                  (False, ["--legacy-peer-deps"], "")]:
        yield Case(flags + ["--json", *args], files=project(optional=optional),
                   env={"UV_THREADPOOL_SIZE": "1"}), "absent", code


def debug_groups(raw):
    groups = []
    for line in raw.splitlines(keepends=True):
        index, record = line.split(b" ", 1)
        if index == str(len(groups)).encode():
            groups.append([])
        if index != str(len(groups) - 1).encode() or not record.endswith(b"\n"):
            raise AssertionError(("invalid event ordering", line))
        groups[-1].append(record)
    return [b"".join(group) for group in groups]


def check_debug(log, left, right, start, end):
    # Keep a byte-level diff and check *all* common event groups including
    # the five ERESOLVE events. JS-only groups have their own assertions.
    import difflib
    diff = difflib.diff_bytes(difflib.unified_diff, left.splitlines(keepends=True), right.splitlines(keepends=True))
    (log / "debug.diff").write_bytes(b"".join(diff))
    a, b = debug_groups(left), debug_groups(right)
    if len(a) != 35 or len(b) != 24:
        raise AssertionError((log, "debug event counts", len(a), len(b)))
    if (a[:12], a[19:24], a[28:]) != (b[:12], b[12:17], b[17:]):
        raise AssertionError((log, "shared debug events"))
    if b[12] != b"error code ERESOLVE\n" or b[14] != b"error\n" or b"For a full report see:" not in b[16]:
        raise AssertionError((log, b[12:17]))
    if not re.fullmatch(rb"silly packumentCache heap:\d+ maxSize:\d+ maxEntrySize:\d+\n", a[12]):
        raise AssertionError((log, a[12]))
    if a[13] != b"silly idealTree buildDeps\n" or not all(
            m.startswith(b"silly fetch manifest ") for m in a[14:17]):
        raise AssertionError((log, a[13:17]))
    if not a[17].startswith(b"silly packumentCache full:") or not a[17].endswith(b" cache-miss\n"):
        raise AssertionError((log, a[17]))
    if not a[18].startswith(b"verbose stack Error: unable to resolve dependency tree\n") or (
            b"#failPeerConflict" not in a[18] or b"Arborist.buildIdealTree" not in a[18]):
        raise AssertionError((log, a[18]))
    for row, key in zip(a[24:28], [b"reify", b"reify:loadTrees", b"idealTree:buildDeps", b"idealTree:#root"],
                        strict=True):
        stamp = row.removeprefix(b"silly unfinished npm timer " + key + b" ").rstrip(b"\n")
        if not stamp.isdigit() or not start <= int(stamp) <= end:
            raise AssertionError((log, row, start, end))


def normalize(raw, root, mode, result):
    code, out, err, files, first, last = result
    start, end = int(first * 1000), int(last * 1000)
    tree = normalize_cache(files, raw / "index", start, end, pacote=True)
    folder = {"custom": "reports", "file": "project/package.json"}.get(mode, "cache/_logs")
    prefix = str(root / folder).encode() + b"/"
    pattern = re.compile(re.escape(prefix) + b"(" + STAMP.pattern + rb")-(?=debug-0\.log|eresolve-report\.txt|[\n])")
    stamps = set()

    def clock(stamp):
        when = datetime.strptime(stamp.decode(), "%Y-%m-%dT%H_%M_%S_%fZ").replace(tzinfo=timezone.utc)
        if not first - 0.001 <= when.timestamp() <= last:
            raise AssertionError((raw, stamp, first, last))
        stamps.add(stamp)
        return b"<RUN>"

    def replace(data):
        return pattern.sub(lambda m: prefix + clock(m[1]) + b"-", data)

    reports = []
    debug = None
    normalized = {}
    for k, v in tree.items():
        if k.startswith(folder + "/"):
            name = k[len(folder) + 1:].encode()
            stamp = STAMP.match(name)
            if not stamp or name[24:] not in (b"-debug-0.log", b"-eresolve-report.txt"):
                raise AssertionError((raw, "unexpected log file", k))
            k = folder + "/" + (clock(stamp[0]) + name[24:]).decode()
            if v[:2] != ("file", 0o644):
                raise AssertionError((raw, k, v[:2]))
            body = replace(v[2])
            if name.endswith(b"-debug-0.log"):
                if debug is not None:
                    raise AssertionError((raw, "duplicate debug log"))
                debug = body
            else:
                reports.append(body)
            v = (*v[:2], body)
        if k in normalized:
            raise AssertionError((raw, k))
        normalized[k] = v
    out, err = replace(out), replace(err)
    if len(stamps) > 1 or (debug is not None) != (mode == "debug"):
        raise AssertionError((raw, "inconsistent run ids or logs", stamps))
    expected = mode in ("present", "custom", "debug")
    if len(reports) != int(expected):
        raise AssertionError((raw, mode, len(reports)))
    if expected:
        log = prefix + b"<RUN>-debug-0.log" if mode == "debug" else b""
        header = b"'Log files:\n" + log + b"\n\n# npm resolution error report\n\n"
        if not reports[0].startswith(header) or b"\x1b" in reports[0] or not reports[0].endswith(b"\n"):
            raise AssertionError((raw, "invalid report", reports[0][:200]))
        if prefix + b"<RUN>-eresolve-report.txt" not in out + err:
            raise AssertionError((raw, "missing report path"))
    return (code, out, err, normalized), start, end



def placement(count=1, dep="host", prefix="plugin", version="2", root_id=True, secondary=False, req=None):
    root = {"name": "example", "version": "1.0.0"} if root_id else {}
    docs = {dep: {"1.0.0": {}, "2.0.0": {}, "3.1.2": {}}}
    edges = {}
    for i in range(count + 1):
        name = prefix + f"-{i:02d}"
        edges[name] = "*"
        peers = {dep: "1" if i < count else version}
        if secondary and i:
            peers[prefix + "-00"] = "*"
        docs[name] = {"1.0.0": {"peerDependencies": peers}}
    if req:
        edges[dep] = req
    root["dependencies"] = edges
    return root, docs


def registry_conflicts(npm, binary, raw):
    # place-dep.js failPeerConflict and build-ideal-tree.js #failPeerConflict.
    # No tarball should be requested, not even on --dry-run.
    def cases():
        for options in [{}, {"root_id": False}, {"dep": "@garden/host", "prefix": "@abc/widget"},
                        {"count": 3}, {"count": 8}, {"count": 13}, {"count": 6, "version": "3.1.2"},
                        {"count": 7, "prefix": "long-name-of-a-plugin"}, {"req": "*"},
                        {"req": "1"}, {"count": 3, "secondary": True}]:
            for flags in [[], ["--strict-peer-deps", "--color=always"], ["--dry-run"], ["--package-lock-only"]]:
                yield options, flags
        # A replacement may temporarily detach the provider of a valid
        # peer. A failed independent placement must precede extraction.
        for field in ["dependencies", "peerDependencies"]:
            for prior in ([False, True] if field == "dependencies" else [False]):
                for flags in [[], ["--strict-peer-deps"], ["--dry-run"], ["--package-lock-only"],
                              ["--install-strategy=linked"], ["--install-strategy=nested"]]:
                    yield {"alias": field, "prior": prior}, flags

    def check(item):
        i, (options, flags) = item
        add = []
        initial = {}
        if "alias" in options:
            project = {"name": "app", "version": "1.0.0", "dependencies": {"addon": "1"}}
            project.setdefault(options["alias"], {})["host"] = "^1"
            docs = {"host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}},
                    "leaf": {"1.0.0": {"dependencies": {"host": "2"}}},
                    "addon": {"1.0.0": {"peerDependencies": {"host": "*"}}}}
            if options["prior"]:
                initial["project/node_modules/host/package.json"] = json.dumps({"name": "host", "version": "1.2.0"})
            add = ["host@npm:leaf@1", "--maxsockets=1"]
        else:
            project, docs = placement(**options)
        args = ["install", *add, "--no-fund", "--no-audit", "--ignore-scripts", "--json", *flags]
        case = Case(args, files={"project/package.json": json.dumps(project), **initial}, dirs=("cache/_logs",),
                    env={"UV_THREADPOOL_SIZE": "1"})
        log = raw / f"registry-{i}"
        log.mkdir()

        def route(base, method, path, headers, body):
            name = unquote(path.lstrip("/"))
            if method != "GET" or body or name not in docs:
                raise AssertionError((log, method, path, body))
            doc = package(name, docs[name])
            doc["time"] = {}
            for j, (version, info) in enumerate(doc["versions"].items()):
                content = package_bytes(info)
                info["dist"] = {"tarball": base + name + "/" + version + ".tgz",
                                "shasum": hashlib.sha1(content).hexdigest()}
                doc["time"][version] = f"202{j}-02-01T00:00:00.000Z"
            return Reply(doc)

        results = []
        with Registry(route, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            for label, cmd in (("npm", reference_command(npm, args)), ("vnpm", [binary])):
                root.mkdir()
                cwd, env = fixture(case, root, isolated_env)
                env.update(server.env())
                target = log / label
                server.requests.clear()
                before = snapshot(cwd)
                result = execute(cmd, args, cwd, env, target, ports=(server.server.server_port,))
                if snapshot(cwd) != before:
                    raise AssertionError((target, "failed peer placement changed the project"))
                (target / "requests").write_text(repr(server.requests))
                values, _, _ = normalize(target, root, "present", result)
                results.append((*values, list(server.requests)))
                shutil.rmtree(root)
        a, b = results
        compare_results(str(log), a, b)
        _, out, _, files, requests = a
        error = json.loads(out)["error"]
        candidate = options.get("req") == "1" or options.get("secondary", False)
        expected = "unable to resolve dependency tree" if candidate else "could not resolve"
        if a[0] != 1 or error["code"] != "ERESOLVE" or error["summary"] != expected:
            raise AssertionError((log, a[:3]))
        if "alias" in options:
            # A peer-only add resolves the explicit request first. Without
            # a previous provider both placements prefetch the child.
            paths = ["/leaf", "/addon"] if options["alias"] == "peerDependencies" else ["/addon", "/leaf"]
            paths += ["/host"] * (1 if options["prior"] else 2)
            if [path for _, path, _, _ in requests] != paths:
                raise AssertionError((log, paths, requests))
        elif {unquote(path.lstrip("/")) for _, path, _, _ in requests} != set(docs) or len(requests) != len(docs):
            raise AssertionError((log, requests))
        report = files["cache/_logs/<RUN>-eresolve-report.txt"][2].decode()
        if ("Conflicting peer dependency:" in report) == candidate:
            raise AssertionError((log, report))
        if "alias" in options and ('peer host@"*" from addon@1.0.0' not in report
                                   or "Conflicting peer dependency: host@2.0.0" not in report):
            raise AssertionError((log, report))
        if options.get("count", 1) > 2 and not candidate:
            count = options["count"]
            detail = error["detail"]
            if "--color=always" not in flags and f"{count - 2} more (" not in detail:
                raise AssertionError((log, detail))
            if " more (" in report or report.count('peer host@"1" from ') != count:
                raise AssertionError((log, report))
        return len(requests)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(check, enumerate(cases())))
    print(f"Peer placement errors: {len(counts)} CLI pairs, {sum(counts)} local requests. Raw output in {raw}.")


def check_peer_errors(npm, binary):
    base = BIN.parent / "peer-raw"
    base.mkdir(exist_ok=True, parents=True)
    raw = Path(tempfile.mkdtemp(prefix="errors-", dir=base))

    def check(item):
        i, (case, mode, code) = item
        logs = raw / str(i)
        logs.mkdir()
        results = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            for label, cmd in (("npm", reference_command(npm, case.args)), ("vnpm", [binary])):
                root.mkdir()
                cwd, env = fixture(case, root, isolated_env)
                target = logs / label
                result = execute(cmd, case.args, cwd, env, target)
                results.append(normalize(target, root, mode, result))
                shutil.rmtree(root)
        (a, start, end), (b, _, _) = results
        if a[0] != int(bool(code)) or (code and "--json" in case.args and json.loads(a[1])["error"]["code"] != code):
            raise AssertionError((logs, code, a[:3]))
        if a[:3] != b[:3]:
            raise AssertionError((logs, case.args, a[:3], b[:3]))
        changed = {k for k in a[3].keys() | b[3].keys() if a[3].get(k) != b[3].get(k)}
        debug = "cache/_logs/<RUN>-debug-0.log"
        if changed != ({debug} if mode == "debug" else set()):
            raise AssertionError((logs, "filesystem", changed))
        if mode == "debug":
            check_debug(logs, a[3][debug][2], b[3][debug][2], start, end)
        return mode == "debug"

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        debug = list(pool.map(check, enumerate(cases())))
    print(f"Peer errors: {len(debug)} CLI output pairs, {sum(debug)} debug log differences checked separately. "
          f"Raw output in {raw}.")
    registry_conflicts(npm, binary, raw)
