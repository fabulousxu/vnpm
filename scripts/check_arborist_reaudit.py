"""Direct repairs with a transport failure or a rejected second inventory."""

import ast
from collections import Counter
from itertools import product
from pathlib import Path
import tempfile
from time import sleep

from check_arborist_advisories import ANSI, STYLES
from check_arborist_audit import malformed_frames
from check_arborist_diagnostics import annotate, failed, stack
from check_arborist_fix import fixture, posts, BULK
from check_arborist_ideal import online
from check_arborist_log import LOG, normalizer
from check_arborist_timing import Phases
from check_audit_fix import serve, advisory
from mock_registry import Reply
from reference import BIN
from tree_doctor import compare


def sequence(first, second, delay=0):
    # Each CLI must send exactly two requests. The fixture also rejects
    # unexpected paths, methods and inventory bodies.
    ordinary = serve()
    sent = 0

    def response(url, method, path, headers, body):
        nonlocal sent
        default = ordinary(url, method, path, headers, body)
        if method == "POST":
            sent += 1
            if delay and not sent % 2:
                sleep(delay)
            return (first if sent % 2 else second) or default
        return default

    return response


def samples():
    unavailable = Reply({"error": "unsupported"}, 503)
    bad_json = Reply(b"invalid JSON")
    both = [(r, s) for r in (unavailable, bad_json, None) for s in (unavailable, bad_json, None)]
    changes = [(None, Reply({})), (Reply({}), None), (None, Reply({"p": [advisory(42, "*")]}))]
    for (first, second), force, style in product(both + changes, (False, True), (*STYLES, "--quiet")):
        mode = "--package-lock-only" + (" --force" if force else "")
        case, _ = fixture("1.0.0", mode, style)
        yield case, sequence(first, second), first, second


def split(npm, label, c, raw, log, first, second):
    visible = log or "--loglevel=silly" in c.args or "--loglevel=verbose" in c.args
    if visible and first and failed(first):
        frames = stack(npm, first, not log and "--colors" in c.args, explicit=True)
        if raw.count(frames) != int(label == "js"):
            raise AssertionError(("first audit", label, c.args, frames, raw))
        raw = raw.replace(frames, b" {\n")
    if second:
        raw = annotate(npm, c, label, raw, second, log)
    if "--timing" not in c.args and ("--loglevel=silly" not in c.args or "--no-timing" in c.args):
        return raw, b"", None
    rows = raw.splitlines(keepends=True)
    plain = [ANSI.sub(b"", r) for r in rows]

    def timer(key):
        marker = b"<pid> info timeEnd " + key + b" <time>s\n"
        if plain.count(marker) != 1:
            raise AssertionError((key, raw))
        return plain.index(marker)

    save = timer(b"reify:save")
    begin = timer(b"reify:loadTrees")
    result = timer(b"reify")
    if not timer(b"audit") < begin < save < result or not begin < timer(b"reify:audit") < result:
        raise AssertionError(("repair timing", c.args, raw))
    if log or "--loglevel=silly" in c.args:
        requests = [i for i, r in enumerate(plain) if r.startswith(b"<pid> silly audit bulk request ")]
        if not len(requests) == 2 or not requests[0] < begin < requests[1] < save:
            raise AssertionError((requests, raw))
    row = rows.pop(save)
    return b"".join(rows), row, save


def check_pair(npm, dest, c, a, b, first, second):
    req, other = [ast.literal_eval((dest / name / "http").read_text()) for name in ("js", "lean")]
    version = "1.1.0" if first is None and "--force" in c.args else "1.0.0"
    expected = [BULK] + (["/p", "/p"] if first is None else []) + [BULK]
    if first is not None and second is None:
        expected.append("/p")
    if (req != other or [r[1] for r in req] != expected or
            posts(req) != [{"p": ["1.0.0"]}, {"p": [version]}]):
        raise AssertionError((c.args, req, other, expected, dest))
    if (a[:2] != b[:2] or a[:2] != (0, b"resolved 2 deps in <time>s\n") or
            "project/node_modules" in b[3]):
        raise AssertionError((c.args, dest, a[:3], b[:3]))
    left, right = a[3].copy(), b[3].copy()
    jobs = [("stderr", a[2], b[2])]
    if LOG in left:
        x, y = left.pop(LOG), right.pop(LOG)
        if x[:2] != y[:2]:
            raise AssertionError((c.args, dest, x[:2], y[:2]))
        jobs.append((LOG, x[2], y[2]))
    if left != right:
        raise AssertionError((c.args, compare(a, b), dest))
    mixed = {}
    for key, x, y in jobs:
        js = split(npm, "js", c, x, key == LOG, first, second)
        native = split(npm, "lean", c, y, key == LOG, first, second)
        if js[:2] != native[:2]:
            raise AssertionError((key, c.args, dest, js, native))
        if js[2] != native[2]:
            mixed[key] = (js[2], native[2])
    if mixed:
        (dest / "interleaving").write_text(repr(mixed))
        return "concurrent"
    return "direct" if a == b else "JS frames"


def replies(npm, root):
    counters = Counter()
    trials = list(samples())
    for i, c, _, a, b in online(npm, root, [trial[:2] for trial in trials], normalizer(npm, Phases)):
        counters[check_pair(npm, root / f"registry-{i}", c, a, b, *trials[i][2:])] += 1
    if len(trials) != 216 or sum(counters.values()) != len(trials):
        raise AssertionError(counters)
    return counters


def problems():
    responses = [
        ("iterable", {"p": 1}, "advisories is not iterable"),
        ("null", {"p": [None]}, "Cannot read properties of null (reading 'id')"),
        ("scalar", {"p": [False]}, "Cannot create property 'name' on boolean 'false'"),
        ("extra", {"z": [advisory()]}, "Refusing a package outside the audit request"),
        ("mixed", {"p": [advisory()], "z": [advisory()]}, "Refusing a package outside the audit request"),
    ]
    for (kind, body, msg), mode, style in product(responses, ("", "--package-lock-only", "--install-strategy=linked",
            "--install-strategy=linked --package-lock-only"), ("--quiet", "--loglevel=silly", "--loglevel=info")):
        case, _ = fixture("1.0.0", "--force " + mode, style)
        yield case, sequence(None, Reply(body)), kind, msg.encode(), False
    # Keep all original races. Additionally let the independent JS
    # reifier await the result of a deliberately slow loopback endpoint.
    for (kind, body, msg), style in product(responses[:3], ("--quiet", "--loglevel=silly")):
        case, _ = fixture("1.0.0", "--force --package-lock-only", style)
        yield case, sequence(None, Reply(body), delay=0.35), kind, msg.encode(), True


def rejected(npm, kind, msg, raw):
    """An already waiting caller catches the rejection. Earlier failures
    can go through Node's uncaught rejection path. Check the full frame
    sequence in either case without requiring vnpm to mimic a Node crash."""
    frames = malformed_frames(npm, kind)[:-1]
    title = b"TypeError: " + msg
    if b"\nNode.js v" in raw:
        detail = title + b"".join(b"\n    at " + f.encode() for f in frames) + b"\n\nNode.js v"
        if raw.count(detail) != 1 or raw.count(title) != 1:
            raise AssertionError((detail, raw))
        return "Node rejection"
    frames.append(f"async Arborist.reify ({npm}/workspaces/arborist/lib/arborist/reify.js:309:24)")
    for lead in (b"<pid> error ", b""):
        block = b"\n" + lead + title + b"".join(b"\n" + lead + b"    at " + f.encode() for f in frames) + b"\n"
        if raw.count(block) != 1:
            raise AssertionError((block, raw))
    return "caught"


def safeguards(npm, root):
    trials = list(problems())
    counts = Counter()
    for i, c, _, a, b in online(npm, root, [trial[:2] for trial in trials], normalizer(npm, Phases)):
        dest = root / f"registry-{i}"
        kind, msg, slow = trials[i][2:]
        js, lean = [ast.literal_eval((dest / label / "http").read_text()) for label in ("js", "lean")]
        paths = [req[1] for req in js[4:]]
        if (lean != js[:4] or [r[1] for r in lean] != [BULK, "/p", "/p", BULK] or
                posts(lean) != [{"p": ["1.0.0"]}, {"p": ["1.1.0"]}]):
            raise AssertionError((c.args, dest, js, lean))
        url = "http://" + lean[0][2]["host"] + "/"
        expected = {k: ("file", 0o644, v.replace("{URL}", url).encode()) for k, v in c.files.items()}
        actual = {k: v for k, v in b[3].items() if k.startswith("project/")}
        if b[:2] != (1, b"") or b[2].count(msg) != 2 or actual != expected:
            raise AssertionError(("refusal", c.args, dest, b[:3], actual))
        only = "--package-lock-only" in c.args
        tar = "/p/-/p-1.1.0.tgz"
        if kind in ("extra", "mixed"):
            if (a[0] or b[2].count(b"EAUDIT") != 2 or
                    [path for path in paths if path != tar] != ["/z", "/z"] or paths.count(tar) != int(not only)):
                raise AssertionError((c.args, kind, a[:3], b[:3], paths, dest))
            outcome = kind
        else:
            if (a[:2] != (1, b"") or b[2].count(b"TypeError: " + msg) != 2 or
                    paths not in ([[]] if only else [[], [tar]])):
                raise AssertionError((c.args, kind, a[:3], b[:3], paths, dest))
            outcome = rejected(npm, kind, msg, a[2])
            if slow and (outcome != 'caught' or a[3]['project/package-lock.json'] == expected['project/package-lock.json']):
                raise AssertionError(('expected a late JS rejection', outcome, dest))
        (dest / "publication").write_text(repr((outcome, paths, {
            k: v for k, v in a[3].items() if k.startswith("project/") and expected.get(k) != v})))
        counts[outcome] += 1
    if sum(counts.values()) != 66 or counts["extra"] != 12 or counts["mixed"] != 12:
        raise AssertionError(counts)
    return counts


def check_reaudit(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="reaudit-", dir=parent))
    replies_seen = replies(npm, root / "responses")
    guarded = safeguards(npm, root / "invalid")
    print(f"Arborist re-audit: {dict(replies_seen)}. Refusals checked separately: {dict(guarded)} at {root}.")
