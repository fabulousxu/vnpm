"""Arborist audit --fix, including the two different inventory POSTs."""

import ast
from collections import Counter
from dataclasses import replace
from itertools import product
import json
from pathlib import Path
import tempfile

from check_arborist_advisories import ANSI, GET, LOAD, PACK, PUT, STYLES, TOTAL
from check_arborist_ideal import online
from check_arborist_integrity import js_stack
from check_arborist_log import LOG, normalizer
from check_arborist_quick import posts
from check_arborist_timing import Phases
from check_audit_fix import job, BULK
from check_cli import Case
from check_fetch import normalize_cache
from mock_registry import Registry
from reference import BIN
from tree_doctor import compare, run


class Repair(Phases):
    def validate(self):
        super().validate()
        t = self.times
        if b"audit" in t and b"reify" in t:
            if t[b"audit"] + t[b"reify"] > t.get(b"bin:audit:script", self.result.wall):
                raise AssertionError(("reify inside audit", t))
        for suffix, key in [(b"", b"audit"), (b"\0" + b"2", b"reify:audit")]:
            report = t.get(b"auditReport:init" + suffix, 0)
            if t.get(b"auditReport:getReport" + suffix, 0) + report > t.get(key, self.result.wall):
                raise AssertionError(("request duration", key, t))
            if TOTAL + suffix in t:
                parts = max(t[GET + suffix], t[PACK + suffix]) + t[LOAD + suffix] + t.get(PUT + suffix, 0)
                if not parts <= t[TOTAL + suffix] <= report:
                    raise AssertionError(("advisory duration", key, t))


def fixture(spec, flags, style, fix="--fix"):
    base, server = job("", spec)
    return Case(f"audit {fix} --ignore-scripts --max-sockets=1 {style} {flags}", files=base.files), server


def samples():
    modes = ("", "--package-lock-only", "--dry-run", "--package-lock-only --dry-run", "--no-package-lock",
             "--no-save", "--save", "--force --package-lock-only", "--force --dry-run", "--force",
             "--save --dry-run", "--save --package-lock-only --dry-run", "--no-package-lock --force",
             "--no-package-lock --dry-run", "--no-package-lock --package-lock-only")
    for spec, flags, style in product(("^1", "1.0.0"), modes, (*STYLES, "--quiet")):
        yield (*fixture(spec, flags, style), spec, flags)
    for spec, flags, style in product(("^1", "1.0.0"), ("--no-audit", "--no-audit --package-lock-only",
            "--no-audit --dry-run", "--offline", "--offline --dry-run", "--offline --package-lock-only"),
            ("--loglevel=silly", "--loglevel=info", "--quiet", STYLES[4], STYLES[5])):
        yield (*fixture(spec, flags, style), spec, flags)
    for flag, style in product(("--fix=true", "--fix --fix"), ("--quiet", "--loglevel=silly")):
        yield (*fixture("1.0.0", "--force", style, flag), "1.0.0", "--force")


def requests(dest, spec, flags):
    js, lean = [ast.literal_eval((dest / label / "http").read_text()) for label in ("js", "lean")]
    if js != lean:
        raise AssertionError(("requests", js, lean, dest))
    unlocked = "--no-package-lock" in flags
    off = "--no-audit" in flags or "--offline" in flags
    initial = "1.1.0" if unlocked and spec == "^1" else "1.0.0"
    final = initial if off or unlocked else ("1.1.0" if spec == "^1" or "--force" in flags else "1.0.0")
    dry = "--dry-run" in flags
    expected = [] if off else [{"p": [initial]}] + ([] if dry else [{"p": [final]}])
    if posts(js) != expected:
        raise AssertionError((spec, flags, posts(js), expected))
    sequence = ("F" if unlocked else "") + ("" if off else ("AC" if unlocked else "ACF") + ("" if dry else "A"))
    if not dry and "--offline" not in flags and "--package-lock-only" not in flags:
        sequence += "T"
    actual = ""
    for method, path, headers, _ in js:
        if method == "POST" and path == BULK:
            actual += "A"
        elif method == "GET" and path == "/p" and headers["accept"].startswith("application/vnd.npm.install-v1+json;"):
            actual += "C"
        elif method == "GET" and path == "/p" and headers["accept"] == "application/json":
            actual += "F"
        elif method == "GET" and path == f"/p/-/p-{final}.tgz":
            actual += "T"
        else:
            raise AssertionError((method, path, headers, dest))
    if actual != sequence:
        raise AssertionError((spec, flags, actual, sequence, dest))
    return final


def null_report(npm, raw, colors):
    source = npm / "workspaces/arborist/bin/audit.js"
    frames = [f"    at printReport ({source}:8:29)", f"    at {source}:43:7"]
    for prefix in ["<pid> " + ("\x1b[35merror\x1b[39m " if colors else "error "), ""]:
        block = "".join("\n" + prefix + line for line in frames).encode() + b"\n"
        if raw.count(block) != 1:
            raise AssertionError((block, raw))
        raw = raw.replace(block, b"\n")
    return raw


def interleaving(raw, case, file):
    """The first POST and solution are serial. Only the second request
    runs concurrently with extracting the tarball or saving the lock."""
    rows = raw.splitlines(keepends=True)
    plain = [ANSI.sub(b"", row) for row in rows]
    if "--quiet" in case.args and not file:
        # --quiet maps to warn. Forced moves outside the declared
        # range must be visible even without the tree and HTTP log.
        pinned = json.loads(case.files["project/package.json"])["dependencies"]["p"] == "1.0.0"
        warns = pinned and "--force" in case.args and "--no-package-lock" not in case.args
        expected = b"<pid> warn audit Updating p to 1.1.0, which is outside your stated dependency range.\n"
        if raw != (expected if warns else b""):
            raise AssertionError((case.args, raw))
        return rows, [], []
    timed = "--timing" in case.args or ("--loglevel=silly" in case.args and "--no-timing" not in case.args)
    debug = file or "--loglevel=silly" in case.args

    def find(stem):
        return [i for i, row in enumerate(plain) if row.startswith(b"<pid> " + stem)]

    def timer(label, n):
        indices = find(b"info timeEnd " + label + b" ")
        if len(indices) != n:
            raise AssertionError((label, n, indices, raw))
        return indices[-1]

    post = find(b"http fetch POST 200 ")
    if len(post) != 2:
        raise AssertionError(("expected two audits", case.args, post, raw))
    selected = [post[1]]
    if timed:
        start = timer(b"reify:loadTrees" if "--package-lock-only" in case.args else b"reify:loadBundles", 1)
        if not post[0] < timer(b"audit", 1) < start < post[1]:
            raise AssertionError(("early response", raw))
        selected.append(timer(b"auditReport:getReport", 2))
    if debug:
        submitted = find(b"silly audit bulk request ")
        reports = find(b"silly audit report {")
        hits = find(b"silly packumentCache corgi:")
        if (len(submitted) != 2 or len(reports) != 2 or len(hits) != 3 or
                not submitted[0] < post[0] < reports[0] < submitted[1] < post[1] < reports[1] or
                not plain[hits[-1]].endswith(b" cache-hit\n")):
            raise AssertionError(("inventory order or metadata hit", raw))
        end = plain.index(b"<pid> silly }\n", reports[1])
        selected.extend(range(reports[1], end + 1))
        selected.append(hits[-1])
    if timed:
        selected.extend(timer(label, 2) for label in (PACK, GET, LOAD, TOTAL, b"auditReport:init"))
        selected.append(timer(b"reify:audit", 1))
        if selected[-1] > timer(b"reify", 1):
            raise AssertionError(("late report", raw))
    if selected != sorted(set(selected)):
        raise AssertionError(("overlapping results", selected, raw))
    mask = set(selected)
    return [row for i, row in enumerate(rows) if i not in mask], [rows[i] for i in selected], selected


def check_case(npm, dest, c, spec, flags, a, b):
    final = requests(dest, spec, flags)
    if a[:2] != b[:2]:
        raise AssertionError((c.args, dest, a[:2], b[:2]))
    disabled = "--no-audit" in flags
    dry = "--dry-run" in flags
    offline = "--offline" in flags
    if not dry and (disabled or offline and "--package-lock-only" not in flags):
        if a[:2] != (1, b""):
            raise AssertionError((c.args, a[:2]))
        remove = null_report if disabled else js_stack
        err = remove(npm, a[2], "--colors" in c.args)
        if compare((a[0], a[1], err, a[3]), b):
            raise AssertionError((c.args, dest, err, b[2]))
        return "disabled" if disabled else "offline"
    if a[:2] != (0, b"resolved 2 deps in <time>s\n"):
        raise AssertionError((c.args, dest, a[:3]))
    if dry or offline:
        if a != b or "project/node_modules" in b[3]:
            raise AssertionError((c.args, dest, compare(a, b)))
        return "direct"
    if "--package-lock-only" not in flags:
        if json.loads(b[3]["project/node_modules/p/package.json"][2])["version"] != final:
            raise AssertionError(("installed version", c.args, dest))
    elif "project/node_modules" in b[3]:
        raise AssertionError(("installed in lock-only", c.args, dest))
    left, right = a[3].copy(), b[3].copy()
    streams = [("stderr", a[2], b[2])]
    if LOG in left:
        x, y = left.pop(LOG), right.pop(LOG)
        if x[:2] != y[:2]:
            raise AssertionError((c.args, dest, x[:2], y[:2]))
        streams.append((LOG, x[2], y[2]))
    if left != right:
        raise AssertionError((c.args, dest, compare(a, b)))
    differences = {}
    for key, x, y in streams:
        l, r = [interleaving(stream, c, key == LOG) for stream in (x, y)]
        if l[:2] != r[:2] or (l[2] != r[2]) != (x != y):
            raise AssertionError((c.args, dest, key, l, r))
        if x != y:
            differences[key] = (l[2], r[2])
    if differences:
        (dest / "interleaving").write_text(repr(differences))
        return "concurrent"
    return "direct"


def timed_repair(case):
    # Upstream starts reify while audit is still on the stack, even on a
    # real install. Limit first-use compilation and concurrent VM work on
    # the cases that report timing, keeping every duration check unchanged.
    flags = case.args.split()
    return ("--timing" in flags or "--logfile=logs/output.log" in flags or
            ("--loglevel=silly" in flags and "--no-timing" not in flags))


def repair_runs(npm, root, trials, eager):
    results = online(npm, root, trials, normalizer(npm, Repair), eager=eager)
    if len(results) != len(trials):
        raise AssertionError((len(results), len(trials)))
    for i, c, *_ in results:
        dest = root / f"registry-{i}"
        expected = eager(c) if callable(eager) else eager
        for label in ("js", "lean"):
            engine = (dest / label / "engine").read_text().split()
            for flag in ("--no-lazy", "--single-threaded"):
                if (flag in engine) != (label == "js" and expected):
                    raise AssertionError((c.args, label, engine))
    return results


def check_fix(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="audit-fix-", dir=parent))
    cases = list(samples())
    counts = Counter()
    trials = [(c, route) for c, route, _, _ in cases]
    for i, c, _, a, b in repair_runs(npm, root, trials, timed_repair):
        spec, flags = cases[i][2:]
        counts[check_case(npm, root / f"registry-{i}", c, spec, flags, a, b)] += 1
    if len(cases) != 334 or sum(counts.values()) != len(cases) or counts["disabled"] != 20 or counts["offline"] != 10:
        raise AssertionError(counts)
    stock = root / "default-engine"
    extra = [cases[i] for i in (18, 93, 156, 198, 6, 24, 94)]
    for i, c, _, a, b in repair_runs(npm, stock, [s[:2] for s in extra], False):
        spec, flags = extra[i][2:]
        if not timed_repair(c):
            raise AssertionError(c.args)
        check_case(npm, stock / f"registry-{i}", c, spec, flags, a, b)
    guarded = controls(npm, root / "controls")
    edited = stale(npm, root / "stale")
    if (guarded, edited) != (21, 12):
        raise AssertionError((guarded, edited))
    print(f"Arborist audit --fix: {dict(counts)} + {len(extra)} default VM, {guarded} restricted switches and {edited} edit races at {root}.")


def controls(npm, root):
    """Each unsafe JS coercion gets two complete controls from the same
    server, a normal fix and a read-only audit with explicit false."""
    js = ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]
    native = [BIN / "vnpm-arborist"]
    labels = ("truthy", "write", "read", "veto")
    flags = ("--fix=0", "--fix=yes", "--fix=1", "--fix=unexpected", "--fix --no-fix",
             "--no-fix --no-fix", "--no-fix --fix")
    total = 0
    for fix, mode in product(flags, ("", "--package-lock-only", "--force")):
        case, response = fixture("1.0.0", mode, "--quiet", fix)
        with Registry(response, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            files = {k: v.replace("{URL}", server.url) for k, v in case.files.items()}
            results = []
            for label, flag, argv in zip(labels, [fix, "--fix", "--no-fix", fix], [js, js, js, native], strict=True):
                dest = root / str(total) / label
                args = f"audit {flag} --ignore-scripts --max-sockets=1 --quiet {mode}"
                c = Case(f"{args} --registry={server.url} --fetch-retries=0", files=files)
                start = len(server.requests)
                raw = run(c, Path(td) / "fixture", argv, [server.server.server_port])
                raw.archive(dest)
                req = server.requests[start:]
                (dest / "http").write_text(repr(req))
                (dest / "args").write_text(c.args)
                status, out, err, snap = Repair(raw).normalize()
                snap = normalize_cache(snap, dest / "index", raw.start // 10**6, raw.end // 10**6,
                                       pacote=True, audit=True)
                results.append((status, out, err, snap, req))
            truthy, write, read, veto = results
            if truthy != write or read != veto or write[0] or read[0]:
                raise AssertionError((fix, mode, total, results))
            if len(posts(write[4])) != 2 or posts(read[4]) != [{"p": ["1.0.0"]}]:
                raise AssertionError((fix, mode, total, results))
            actual = {k: v[2] for k, v in veto[3].items() if k.startswith("project/")}
            if actual != {k: v.encode() for k, v in files.items()} or write[3] == read[3]:
                raise AssertionError(("unexpected write", fix, mode, actual))
            total += 1
    return total


def stale(npm, root):
    count = 0
    for target, mode in product(("package.json", "package-lock.json", "yarn.lock", "node_modules/.package-lock.json"),
                                ("", "--package-lock-only", "--dry-run --save")):
        case, real = fixture("1.0.0", "--force " + mode, "--loglevel=silly")
        dest = root / str(count)
        for name, argv in [("js", ["node", "--no-global-search-paths", npm / "workspaces/arborist/bin/index.js"]),
                           ("lean", [BIN / "vnpm-arborist"])]:
            changes = []

            def reply(url, method, path, headers, body):
                if method == "POST" and not changes:
                    file = base / "project" / target
                    file.parent.mkdir(parents=True, exist_ok=True)
                    changes.append((file.read_bytes() if file.exists() else b"") + b"\n\n")
                    file.write_bytes(changes[0])
                return real(url, method, path, headers, body)

            with Registry(reply, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
                base = Path(td) / "fixture"
                c = replace(case, args=f"{case.args} --registry={server.url} --fetch-retries=0",
                            files={k: v.replace("{URL}", server.url) for k, v in case.files.items()})
                raw = run(c, base, argv, [server.server.server_port])
                raw.archive(dest / name)
                (dest / name / "http").write_text(repr(server.requests))
                (dest / name / "args").write_text(c.args)
                paths = [r[1] for r in server.requests]
                if len(changes) != 1:
                    raise AssertionError((target, mode, name, paths))
                if name == "js":
                    after = [] if "--dry-run" in mode else [BULK] + ([] if mode else ["/p/-/p-1.1.0.tgz"])
                    if raw.status or paths != [BULK, "/p", "/p", *after]:
                        raise AssertionError((dest, target, mode, raw.status, raw.err, paths))
                    if "--dry-run" not in mode and target in ("package.json", "package-lock.json"):
                        if raw.files["project/" + target][2] == changes[0]:
                            raise AssertionError(("upstream preserved concurrent edit", dest))
                else:
                    expected = {k: ("file", 0o644, v.encode()) for k, v in c.files.items()}
                    expected["project/" + target] = ("file", 0o644, changes[0])
                    if "/" in target:
                        expected["project/node_modules"] = ("dir",)
                    actual = {k: v for k, v in raw.files.items() if k.startswith("project/")}
                    if (raw.status != 1 or raw.out or raw.err.count(b"EAUDITSTALE") != 2 or actual != expected or
                            paths != [BULK, "/p"] + (["/p"] if "--dry-run" in mode else [])):
                        raise AssertionError((dest, target, mode, actual, raw.status, raw.err, paths))
        count += 1
    return count
