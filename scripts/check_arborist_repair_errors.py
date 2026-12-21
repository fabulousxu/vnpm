"""Failed repair stages with synthetic packages and controlled shell exits."""

import ast
from collections import Counter
from dataclasses import replace
from itertools import product
import json
from pathlib import Path
import tempfile
from time import monotonic, sleep

from check_arborist_advisories import ANSI, GET, LOAD, PACK, TOTAL
from check_arborist_fix import Repair
from check_arborist_integrity import js_stack as checksum_frames
from check_arborist_ideal import online
from check_arborist_labels import initial, project, LOCK, MODULES, ROOT
from check_arborist_log import normalizer
from check_arborist_quick import posts
from check_arborist_rejections import FAIL, BYPASS, js_stack as script_frames
from check_audit_fix import BULK, job, lock, pack, package
from check_cli import Case
from mock_registry import Registry
from reference import BIN
from tree_doctor import compare, run


def sample(cause, kind, mode, event, prior=False):
    dep = kind + "Dependencies" if kind else "dependencies"
    doc = pack("p")
    child = {"scripts": {event: FAIL}} if cause == "script" else {}
    for manifest in doc["versions"].values():
        manifest.update(child)
    data = lock({"p": "1.0.0"}, pkg=package(**child) if prior else None, kind=dep)
    if prior:
        raw = json.loads(data[LOCK])
        raw["packages"]["node_modules/p"]["optional"] = True
        data[LOCK] = json.dumps(raw)
    if cause == "root":
        data[ROOT] = json.dumps({**json.loads(data[ROOT]), "scripts": {event: FAIL}})
    c, reply = job("", data=data, documents={"p": doc}, broken=cause == "broken")
    flags = "" if prior else "--force"
    return Case(f"audit --fix --max-sockets=1 {flags} {BYPASS} {mode}", files=c.files), reply


def trials():
    for cause, events in (("broken", ("install",)), ("script", ("preinstall", "install", "postinstall")),
                          ("root", ("predependencies", "dependencies", "postdependencies"))):
        for event, kind, style, layout in product(events, ("", "optional"),
                ("--quiet", "--loglevel=info", "--loglevel=silly", "--loglevel=silly --colors"),
                ("", "--foreground-scripts", "--install-strategy=linked", "--install-strategy=linked --foreground-scripts")):
            yield (*sample(cause, kind, f"{style} {layout}", event), cause, kind, layout)


def phases(raw):
    """Verify the two sequences separately when re-audit and extraction
    run concurrently. A rejected reify has a dangling timer, not timeEnd."""
    rows = raw.splitlines(keepends=True)
    plain = [ANSI.sub(b"", x) for x in rows]

    def occurrences(prefix, count):
        matches = [i for i, line in enumerate(plain) if line.startswith(b"<pid> " + prefix)]
        if len(matches) != count:
            raise AssertionError((prefix, count, matches, plain))
        return matches

    def timer(key, count=2):
        return occurrences(b"info timeEnd " + key + b" ", count)[-1]

    first, post = occurrences(b"http fetch POST 200 ", 2)
    before, submitted = occurrences(b"silly audit bulk request ", 2)
    response, report = occurrences(b"silly audit report {", 2)
    cache = occurrences(b"silly packumentCache corgi:", 3)[-1]
    end = plain.index(b"<pid> silly }\n", report)
    if not (before < first < response < timer(b"audit", 1) < timer(b"reify:loadBundles", 1) <
            submitted < post < report < end < cache and plain[cache].endswith(b" cache-hit\n")):
        raise AssertionError(("audit stages", plain))
    ordering = [post, timer(b"auditReport:getReport"), *range(report, end + 1), cache]
    ordering.extend(timer(key) for key in (PACK, GET, LOAD, TOTAL, b"auditReport:init"))
    ordering.append(timer(b"reify:audit", 1))
    limit = timer(b"bin:audit:init", 1)
    if ordering != sorted(set(ordering)) or ordering[-1] >= limit:
        raise AssertionError((ordering, plain))
    mask = set(ordering)
    return ([line for i, line in enumerate(rows) if i not in mask],
            [rows[i] for i in ordering], ordering)


def info_order(raw):
    """After the second manifest and before the first tarball response
    the POST can finish immediately before or after the cache message."""
    rows = raw.splitlines(keepends=True)
    meta = [i for i, r in enumerate(rows) if r.startswith(b"<pid> http fetch GET 200 ") and
            r.endswith(b"/p <ms>ms (cache skip)\n")]
    post = [i for i, r in enumerate(rows) if r.startswith(b"<pid> http fetch POST 200 ")]
    cache = [i for i, r in enumerate(rows) if r.startswith(b"<pid> http cache p@")]
    if len(meta) != 2 or len(post) != 2 or len(cache) != 1 or not post[0] < meta[0] < meta[1]:
        raise AssertionError(("request history", rows))
    if ({post[1], cache[0]} != {meta[1]+1, meta[1]+2} or
            not rows[meta[1]+3].startswith(b"<pid> http fetch GET ") or
            b"/p/-/p-1.1.0.tgz " not in rows[meta[1]+3]):
        raise AssertionError(("response window", rows))
    row = rows.pop(post[1])
    return rows, row, post[1]


def linked_failure(c, dest, a, b, kind, js, lean):
    # Both answers received the same synthetic archive. The isolated
    # reference installs different bytes under a 1.1.0 physical key.
    if (js != lean[:-1] or a[:2] != (0, b"resolved 2 deps in <time>s\n") or
            b[2].count(b"seems to be corrupted. Trying again.") != 2):
        raise AssertionError((c.args, dest, js, lean, a[:3], b[:3]))
    actual = [k for k in a[3] if k.startswith(MODULES + "/.store/p@1.1.0-") and k.endswith("/package.json")]
    if (len(actual) != 1 or json.loads(a[3][actual[0]][2])["version"] != "5.0.0" or
            a[3][MODULES + "/p"][0] != "link" or
            json.loads(a[3][LOCK][2])["packages"]["node_modules/p"]["version"] != "1.1.0"):
        raise AssertionError((dest, actual, project(a[3])))
    if kind == "optional":
        # The exact parent directories also present in the reference
        # remain. Only the physical package and its public link are gone.
        store = actual[0].removesuffix("/node_modules/p/package.json")
        dirs = [MODULES, MODULES + "/.store", store, store + "/node_modules"]
        expected = {k: ("dir",) for k in dirs}
        expected.update((k, a[3][k]) for k in (ROOT, LOCK, MODULES + "/.package-lock.json"))
        if (b[:2] != (0, b"resolved 1 deps in <time>s\n") or project(b[3]) != expected or
                b[3][ROOT] != a[3][ROOT] or b[3][LOCK] != a[3][LOCK] or
                b[3][MODULES + "/.package-lock.json"] != a[3][MODULES + "/.package-lock.json"]):
            raise AssertionError((dest, b[:3], project(b[3])))
    elif (b[:2] != (1, b"") or ANSI.sub(b"", b[2]).count(b"code: 'EINTEGRITY'") != 2 or
          project(b[3]) != initial(c, dest)):
        raise AssertionError((dest, b[:3], project(b[3])))


def verify(npm, dest, c, a, b, cause, kind, layout):
    js, lean = [ast.literal_eval((dest / label / "http").read_text()) for label in ("js", "lean")]
    paths = [BULK, "/p", "/p", BULK, "/p/-/p-1.1.0.tgz"]
    if cause == "broken":
        paths.append(paths[-1])
    if ([r[1] for r in lean] != paths or posts(lean) != [{"p": ["1.0.0"]}, {"p": ["1.1.0"]}] or
            (cause == "broken" and lean[-1] != lean[-2])):
        raise AssertionError((dest, paths, lean))
    if cause == "broken" and "linked" in layout:
        linked_failure(c, dest, a, b, kind, js, lean)
        return "digest"
    required = cause == "root" or kind != "optional"
    if (js != lean or a[:2] != b[:2] or b[0] != int(required) or a[3] != b[3]):
        raise AssertionError((dest, c.args, compare(a, b), js, lean))
    err = a[2]
    if required:
        if cause == "broken":
            err = checksum_frames(npm, err, "--colors" in c.args)
        else:
            err = script_frames(npm, c, err, "root" if cause == "root" else "child")
        if cause == "root":
            if MODULES + "/.package-lock.json" not in b[3] or MODULES + "/p" not in b[3]:
                raise AssertionError(("committed before root hook", dest))
        elif project(b[3]) != initial(c, dest):
            raise AssertionError(("rollback", dest, project(b[3])))
    elif MODULES + "/p" in b[3] or MODULES + "/.package-lock.json" not in b[3]:
        raise AssertionError(("optional dependency", dest, project(b[3])))
    if "--loglevel=silly" in c.args:
        x, y = phases(err), phases(b[2])
        if x[:2] != y[:2] or (x[2] == y[2]) != (err == b[2]):
            raise AssertionError((dest, c.args, x, y))
        if x[2] != y[2]:
            (dest / "interleaving").write_text(repr((x[2], y[2])))
            return "concurrent"
    if "--loglevel=info" in c.args and "linked" not in layout:
        x, y = info_order(err), info_order(b[2])
        if x[:2] != y[:2] or (x[2] == y[2]) != (err == b[2]):
            raise AssertionError((dest, c.args, x, y))
        if x[2] != y[2]:
            (dest / "interleaving").write_text(repr((x[2], y[2])))
            return "concurrent"
    if err != b[2]:
        raise AssertionError((dest, c.args, err, b[2]))
    return "frames" if required else "direct"


def retained_project(npm, root):
    """Native-only safeguards. An optional flag from a stale lock must
    not mask a required script failure or expand its removal set."""
    count = 0
    for kind, style, hook in product(("", "peer", "dev"), ("--quiet", "--loglevel=info", "--loglevel=silly"),
                                      ("preinstall", "install", "postinstall")):
        c, reply = sample("script", kind, style, hook, True)
        dest = root / f"prior-{count}" / "lean"
        with Registry(reply, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            data = {k: v.replace("{URL}", server.url) for k, v in c.files.items()}
            data["project/keep"] = "unchanged\n"
            data["project/node_modules/keep"] = "also unchanged\n"
            case = replace(c, args=f"{c.args} --registry={server.url} --fetch-retries=0", files=data)
            raw = run(case, Path(td) / "fixture", [BIN / "vnpm-arborist"], [server.server.server_port])
            raw.archive(dest)
            req = server.requests
            (dest / "http").write_text(repr(req))
            (dest / "case.txt").write_text(repr(case))
            paths = [r[1] for r in req]
            before = initial(case, dest.parent)
            before[MODULES] = ("dir",)
            if (raw.status != 1 or raw.out or raw.err.count(b"  code: 7,\n") != 2 or
                    raw.err.count(b"{ code: 7, signal: null }") != int(style != "--quiet") or
                    raw.err.count(f"event: '{hook}'".encode()) != 2 or project(raw.files) != before or
                    paths != [BULK, "/p", "/p", BULK, "/p/-/p-1.0.0.tgz"] or
                    posts(req) != [{"p": ["1.0.0"]}] * 2):
                raise AssertionError((dest, c.args, raw.status, raw.err, paths, project(raw.files)))
        count += 1
    return count


def linked_info(case):
    c, _, cause, _, layout = case
    return "linked" in layout and "--loglevel=info" in c.args and cause != "broken"


def delayed_archive(route):
    """Model a tarball slower than the bulk endpoint, on both sides."""
    def reply(url, method, path, headers, data):
        packet = route(url, method, path, headers, data)
        if method == "GET" and path.endswith(".tgz"):
            start = monotonic()
            sleep(0.025)
            if monotonic() - start < 0.025:
                raise AssertionError("short archive delay")
        return packet
    return reply


def immediate(npm, root, cases):
    """Additionally measure immediate delivery of both overlapping responses."""
    selected = [row for row in cases if linked_info(row)]
    counts = Counter()
    for i, c, _, a, b in online(npm, root, [r[:2] for r in selected], normalizer(npm, Repair)):
        dest = root / f"registry-{i}"
        cause, kind = selected[i][2:4]
        js, lean = [ast.literal_eval((dest / label / "http").read_text()) for label in ("js", "lean")]
        required = cause == "root" or kind != "optional"
        if (js != lean or [r[1] for r in js] != [BULK, "/p", "/p", BULK, "/p/-/p-1.1.0.tgz"] or
                posts(js) != [{"p": ["1.0.0"]}, {"p": ["1.1.0"]}] or
                a[:2] != b[:2] or a[0] != int(required) or a[3] != b[3]):
            raise AssertionError((dest, c.args, js, lean, compare(a, b)))
        err = script_frames(npm, c, a[2], "root" if cause == "root" else "child") if required else a[2]
        left, right = err.splitlines(keepends=True), b[2].splitlines(keepends=True)
        bulk = [n for n, r in enumerate(right) if r.startswith(b"<pid> http fetch POST 200 ")]
        tar = [n for n, r in enumerate(right) if b"/p/-/p-1.1.0.tgz <ms>ms" in r]
        if len(bulk) != 2 or tar != [bulk[1] + 1]:
            raise AssertionError((dest, bulk, tar, right))
        at = bulk[1]
        if left == right:
            counts["same"] += 1
        elif left == right[:at] + [right[at+1], right[at]] + right[at+2:]:
            counts["tarball first"] += 1
        else:
            raise AssertionError((dest, c.args, left, right))
    if len(selected) != 24 or sum(counts.values()) != 24:
        raise AssertionError(counts)
    return dict(counts)


def plain_info(case):
    c, _, cause, _, layout = case
    return "linked" not in layout and "--loglevel=info" in c.args and cause != "broken"


def immediate_plain(npm, root, cases):
    """Extra runs with unpaced POST and tarball. The cache observation
    must still precede the archive transfer. Nothing outside this three-row
    window may move, including the hook events and rollback diagnostics."""
    selected = [row for row in cases if plain_info(row)]
    counts = Counter()
    for i, c, _, a, b in online(npm, root, [r[:2] for r in selected], normalizer(npm, Repair)):
        dest = root / f"registry-{i}"
        js, lean = [ast.literal_eval((dest / label / "http").read_text()) for label in ("js", "lean")]
        cause, kind = selected[i][2:4]
        required = cause == "root" or kind != "optional"
        if (js != lean or [r[1] for r in js] != [BULK, "/p", "/p", BULK, "/p/-/p-1.1.0.tgz"] or
                posts(js) != [{"p": ["1.0.0"]}, {"p": ["1.1.0"]}] or
                a[:2] != b[:2] or a[0] != int(required) or a[3] != b[3]):
            raise AssertionError((dest, c.args, js, lean, compare(a, b)))
        err = script_frames(npm, c, a[2], "root" if cause == "root" else "child") if required else a[2]
        left, right = err.splitlines(keepends=True), b[2].splitlines(keepends=True)
        _, post, at = info_order(b[2])
        cache, bulk, tar = right[at-1:at+2]
        if not cache.startswith(b"<pid> http cache p@") or post != bulk or b"/p/-/p-1.1.0.tgz " not in tar:
            raise AssertionError((dest, at, right))
        for label, window in (("same", [cache, bulk, tar]), ("POST first", [bulk, cache, tar]),
                              ("tarball first", [cache, tar, bulk])):
            if left == right[:at-1] + window + right[at+2:]:
                counts[label] += 1
                break
        else:
            raise AssertionError((dest, c.args, left, right))
    if len(selected) != 24 or sum(counts.values()) != 24:
        raise AssertionError(counts)
    return dict(counts)


def check_repair_errors(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="repair-errors-", dir=parent))
    cases = list(trials())
    counts = Counter()
    scheduled = [(s[0], delayed_archive(s[1]) if linked_info(s) or plain_info(s) else s[1]) for s in cases]
    for i, c, _, a, b in online(npm, root, scheduled, normalizer(npm, Repair)):
        result = verify(npm, root / f"registry-{i}", c, a, b, *cases[i][2:])
        counts[result] += 1
    simultaneous = immediate(npm, root / "immediate", cases)
    plain = immediate_plain(npm, root / "plain", cases)
    guarded = retained_project(npm, root)
    if sum(counts.values()) != 224 or counts["digest"] != 16 or guarded != 27:
        raise AssertionError((counts, guarded))
    print(f"Arborist failed repairs: {dict(counts)}, immediate {simultaneous}, plain {plain}, {guarded} required script failures protected at {root}.")
