"""Ordering of direct reify/prune and the concurrent bulk report."""

import ast
from collections import Counter
import json
from pathlib import Path
import tempfile
from threading import Event
from time import monotonic

from check_arborist_ideal import SIMPLE, EXTRA, INSTALLED, DECLARED, MEMBERS, LOCAL, online
from check_arborist_quick import Audit, P, posts
from check_arborist_log import normalizer
from check_cli import Case
from check_install_registry import lock
from check_quick_audit import serve, Reply, BULK
from mock_registry import Registry
from reference import BIN
from tree_doctor import compare, run


def natural():
    for cmd in ("reify", "prune"):
        for data, op in ((SIMPLE, ""), (EXTRA, ""), (INSTALLED, ""), (DECLARED, ""), (MEMBERS, ""),
                         (INSTALLED, "--offline"), (INSTALLED, "--package-lock-only"), (SIMPLE, "--add=p"),
                         (SIMPLE, "--add=p --package-lock-only"), (SIMPLE, "--add=p --dry-run"),
                         (SIMPLE, "--add=p --install-strategy=linked"), (lock(), ""), (lock(), "--package-lock-only")):
            for style in ("--loglevel=silly", "--loglevel=info --timing", "--loglevel=http", "--quiet",
                          "--loglevel=silly --no-timing"):
                c = Case(f"{cmd} --ignore-scripts {style} {op}", files={**data, **LOCAL},
                         env={"UV_THREADPOOL_SIZE": "1"})
                yield c, serve(Reply())


def branch(stream, c, url):
    """Require all enabled events of a single successful audit and
    their order. No other event can be attributed to the audit job."""
    prefix = b"<pid> "
    silent = "--quiet" in c.args
    silly = "--loglevel=silly" in c.args
    timed = "--timing" in c.args or (silly and "--no-timing" not in c.args)
    response = b"http fetch POST 200 " + url.encode() + b" <ms>ms"
    expected = [] if silent else [response]
    if timed:
        expected += [b"info timeEnd auditReport:getReport <time>s"]
    if silly:
        expected += [b"silly audit report {}"]
    if timed:
        expected += [b"info timeEnd auditReport:init <time>s", b"info timeEnd reify:audit <time>s"]
    audit = [prefix + e + b"\n" for e in expected]
    rows = stream.splitlines(keepends=True)
    found = [i for i, line in enumerate(rows) if line in audit]
    if [rows[i] for i in found] != audit:
        raise AssertionError((c.args, stream, audit))

    def index(text):
        marker = prefix + text + b"\n"
        if rows.count(marker) != 1:
            raise AssertionError((marker, stream))
        return rows.index(marker)

    if timed:
        first = b"reify:loadTrees" if "--package-lock-only" in c.args else b"reify:loadBundles"
        if not index(b"info timeEnd " + first + b" <time>s") < found[0] <= found[-1] < index(b"info timeEnd reify <time>s"):
            raise AssertionError(("report outside reify", stream))
    if silly and index(b"silly audit bulk request { p: [ '1.0.0' ] }") >= found[0]:
        raise AssertionError(("report before request", stream))
    return b"".join(row for i, row in enumerate(rows) if i not in found), audit, tuple(found)


def compare_natural(npm, root):
    cases = list(natural())
    counts = Counter()
    for i, c, issues, a, b in online(npm, root, cases, normalizer(npm, Audit)):
        dest = root / f"registry-{i}"
        requests = ast.literal_eval((dest / "js/http").read_text())
        if a[0] or b[0] or any(key != "stderr" for key, _, _ in issues):
            raise AssertionError((c.args, i, issues, root))
        sent = posts(requests)
        if not sent:
            if issues:
                raise AssertionError((i, c.args, issues, dest))
        else:
            if sent != [P]:
                raise AssertionError((i, requests))
            host, = [headers["host"] for method, path, headers, data in requests if method == "POST"]
            original = branch(a[2], c, "http://" + host + BULK)
            native = branch(b[2], c, "http://" + host + BULK)
            if original[:2] != native[:2] or (original[2] != native[2]) != bool(issues):
                raise AssertionError((i, c.args, original, native, dest))
            if issues:
                (dest/"interleaving").write_text(repr((original[2], native[2])))
        counts["different interleaving" if issues else "direct"] += 1
    if sum(counts.values()) != len(cases):
        raise AssertionError(counts)
    return counts


def barrier(npm, dest, cmd, op, style):
    """Do not let the bulk response complete before publication. Verify
    the full observed lock and the HTTP trace at an identical path."""
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base = Path(td)/"project-root"
        lockfile = base/"project/package-lock.json"
        observed = []
        tick = Event()
        plain = serve(Reply())

        def reply(origin, method, path, headers, data):
            if method != "POST":
                return plain(origin, method, path, headers, data)
            if path != BULK:
                raise AssertionError(path)
            limit = monotonic() + 8
            while monotonic() < limit:
                if lockfile.is_file():
                    raw = lockfile.read_bytes()
                    # npm may still be streaming JSON at the first read.
                    if raw.endswith(b"}\n"):
                        obj = json.loads(raw)
                        if obj["packages"]["node_modules/p"]["version"] != "1.0.0":
                            raise AssertionError(obj)
                        observed.append(raw)
                        return Reply()
                tick.wait(0.002)
            raise AssertionError(("no lock during POST", cmd, op, style))

        normalize = normalizer(npm, Audit)
        results, http = [], []
        with Registry(reply, accept_order=True) as server:
            args = f"{cmd} --ignore-scripts {op} {style} --registry={server.url} --fetch-retries=0"
            c = Case(args, files=SIMPLE if "--add=p" in op else INSTALLED)
            for label, cli in (("js", ["node", "--no-global-search-paths", npm/"workspaces/arborist/bin/index.js"]),
                               ("lean", [BIN/"vnpm-arborist"])):
                start = len(server.requests)
                result = run(c, base, cli, [server.server.server_port])
                result.archive(dest/label)
                requests = server.requests[start:]
                (dest/label/"http").write_text(repr(requests))
                http.append(requests)
                status, out, err, files = normalize(c, label, result)
                if status or posts(requests) != [P] or len(observed) != len(http):
                    raise AssertionError((label, c.args, requests, status, err))
                if observed[-1] != files["project/package-lock.json"][2]:
                    raise AssertionError((label, c.args, observed))
                results.append((status, out, err, files))
        issues = compare(*results)
        if issues or http[0] != http[1]:
            raise AssertionError((args, issues, http, dest))


def check_parallel(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="parallel-", dir=dest))
    counts = compare_natural(npm, root/"normal")
    tests = [(cmd, op, style) for cmd in ("reify", "prune")
             for op in ("", "--package-lock-only", "--add=p --package-lock-only")
             for style in ("--loglevel=silly --no-timing", "--loglevel=http", "--quiet")]
    for i, args in enumerate(tests):
        barrier(npm, root/str(i), *args)
    print(f"Arborist audit concurrency: {dict(counts)}, {len(tests)} exact publication barriers. Raw results at {root}.")
