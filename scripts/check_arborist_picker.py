"""Version selection failures through the independent tree commands."""

import ast
from collections import Counter
from itertools import product
from pathlib import Path
import tempfile

from check_arborist_advisories import STYLES, ANSI
from check_arborist_ideal import online
from check_arborist_log import LOG, normalizer
from check_arborist_reaudit import split
from check_arborist_timing import Phases
from check_audit_fix import lock, pack, package, serve
from check_cli import Case
from check_ls import files
from reference import BIN
from tree_doctor import compare


EMPTY = "ENOVERSIONS"
TARGET = "ETARGET"


def documents():
    for spec in ("1.0.0", "^1", "latest", "bad", "^20", "*"):
        yield spec, pack("p", ()), "", EMPTY if spec in ("^1", "^20", "*") else TARGET
        yield spec, pack("p", ("2.0.0", "2.1.0")), "", None if spec in ("latest", "*") else TARGET
    restricted = {"message": "no", "versions": {"1.0.0": {"name": "p", "version": "1.0.0"}}}
    for spec in ("1.0.0", "^1", "latest"):
        yield spec, pack("p"), "--before=2019-01-01", TARGET if spec == "1.0.0" else EMPTY
        yield spec, {"name": "p", "versions": {}}, "", EMPTY if spec == "^1" else TARGET
        yield spec, {"name": "p", "versions": {}, "dist-tags": {}, "policyRestrictions": restricted}, "", (
            TARGET if spec == "latest" else "E403")


def matrix():
    commands = ("ideal", "reify --package-lock-only", "audit --fix --package-lock-only",
                "audit --no-package-lock", "ideal --add=p@9")
    for spec, doc, flags, code in documents():
        for cmd in commands:
            expected = code
            if "--add=p@9" in cmd:
                expected = EMPTY if flags or not (doc["versions"] or "policyRestrictions" in doc) else TARGET
            recurse = spec == "latest" and bool(flags) and "--add=p@9" not in cmd
            data = (lock({"p": spec}) if "--fix" in cmd else
                    files({"": package("app", dependencies={"p": spec})}))
            styles = [STYLES[0], STYLES[4], STYLES[6], "--quiet"]
            if cmd == "ideal":
                styles += [STYLES[0] + " " + mode for mode in (
                    "--tag=foo", "--default-tag=beta", "--colors --tag=foo --default-tag=beta")]
            for style in styles:
                case = Case(f"{cmd} --ignore-scripts --max-sockets=1 {style} {flags}", files=data)
                yield case, serve(documents={"p": doc}), expected, recurse


def frames(npm, c, code, recurse, colors):
    arb = npm / "workspaces/arborist/lib/arborist"

    def library(name):
        return npm / "node_modules" / (f"\x1b[4m{name}\x1b[24m" if colors else name) / "lib"

    pick = library("npm-pick-manifest") / "index.js"
    if code == EMPTY:
        rows = [f"pickManifest ({pick}:141:25)"]
        if recurse:
            rows.append(f"pickManifest ({pick}:103:14)")
        rows.append(f"module.exports ({pick}:188:16)")
    else:
        rows = [f"module.exports ({pick}:210:23)"]
    rows.append(f"RegistryFetcher.manifest ({library('pacote')}/registry.js:194:20)")
    lines = ["    at " + row for row in rows]
    if "--fix" in c.args and "--before=" in c.args:
        return lines + [f"    at async #fetchManifest ({arb}/build-ideal-tree.js:1497:20)"]
    ticks = "    at process.processTicksAndRejections (node:internal/process/task_queues:104:5)"
    lines.append("\x1b[90m" + ticks + "\x1b[39m" if colors else ticks)
    for op, position in (("#fetchManifest", "1497:20"), ("#nodeFromEdge", "1318:19"),
                         ("#buildDepStep", "1155:15"), ("Arborist.buildIdealTree", "192:7")):
        lines.append(f"    at async {op} ({arb}/build-ideal-tree.js:{position})")
    if c.args.startswith("reify ") or "--fix" in c.args:
        lines.append(f"    at async Arborist.reify ({arb}/reify.js:130:5)")
    if "--no-package-lock" in c.args:
        lines.append(f"    at async Arborist.audit ({arb}/index.js:270:7)")
    return lines


def inspect(npm, c, raw, code, recurse, file=False):
    color = "--colors" in c.args and not file
    level = "\x1b[35merror\x1b[39m" if color else "error"
    for prefix in [f"<pid> {level} "] + ([] if file else [""]):
        lines = frames(npm, c, code, recurse, color and bool(prefix))
        block = "".join("\n" + prefix + line for line in lines).encode() + b" {\n"
        if raw.count(block) != 1:
            raise AssertionError((c.args, code, block, raw))
        raw = raw.replace(block, b" {\n")
    if ANSI.sub(b"", raw).count(f"code: '{code}'".encode()) != (1 if file else 2):
        raise AssertionError((c.args, code, raw))
    return raw


def examine(npm, dest, c, issues, a, b, code, recurse):
    if any(k not in ("stderr", LOG) for k, _, _ in issues) or a[:2] != b[:2]:
        raise AssertionError((dest, c.args, issues))
    if code is not None:
        if a[:2] != (1, b""):
            raise AssertionError((dest, c.args, a[:3]))
        if "--fix" in c.args and "--before=" in c.args:
            # The audit already fetched full metadata. Pacote reuses its
            # resolved promise in buildIdealTree, with a shorter stack.
            reqs = ast.literal_eval((dest / "js/http").read_text())
            if [r[0] for r in reqs] != ["POST", "GET"] or reqs[1][2]["accept"] != "application/json":
                raise AssertionError(("expected full cache hit", dest, reqs))
            if "--loglevel=silly" in c.args and ANSI.sub(b"", a[2]).count(b"/p cache-hit\n") != 1:
                raise AssertionError(("missing full cache hit", dest, a[2]))
        err = inspect(npm, c, a[2], code, recurse)
        snap = a[3].copy()
        if LOG in snap:
            k, m, data = snap[LOG]
            snap[LOG] = k, m, inspect(npm, c, data, code, recurse, True)
        mismatch = compare((a[0], a[1], err, snap), b)
        if mismatch:
            raise AssertionError((dest, c.args, mismatch))
        return code
    if a[0]:
        raise AssertionError((dest, c.args, a[:3]))
    if issues:
        if "--fix" not in c.args:
            raise AssertionError((dest, c.args, issues))
        for key, x, y in issues:
            if key == LOG:
                if x[:2] != y[:2]:
                    raise AssertionError((dest, c.args, x, y))
                x, y = x[2], y[2]
            left, right = [split(npm, tag, c, data, key == LOG, None, None) for tag, data in (("js", x), ("lean", y))]
            if left[:2] != right[:2] or left[2] == right[2]:
                raise AssertionError((dest, c.args, left, right))
            (dest / (key.split("/")[-1] + "-order")).write_text(repr((left[2], right[2])))
        return "concurrent"
    return "direct"


def wide():
    for n, spec, mode in product((1, 7, 12, 54, 100, 101, 120, 257), ("^6", "latest", "*"),
                                 ("", "--tag=foo", "--default-tag=beta --colors")):
        versions = [f"1.0.{i}" for i in range(n)]
        tags = {"latest": versions[-1], "foo": versions[n//2], "beta": versions[0]}
        doc = {"name": "p", "versions": {v: {"name": "p", "version": v} for v in versions}, "dist-tags": tags}
        data = files({"": package("app", dependencies={"p": spec})})
        c = Case(f"ideal --ignore-scripts --loglevel=silly {mode}", files=data)
        chosen = tags["beta"] if spec == "*" and "--default-tag" in mode else tags["latest"]
        yield c, serve(documents={"p": doc}), n, None if spec == "^6" else chosen


def wide_checks(npm, root):
    trials = list(wide())
    for i, c, issues, a, b in online(npm, root, [s[:2] for s in trials], normalizer(npm, Phases)):
        n, selected = trials[i][2:]
        dest = root / f"registry-{i}"
        outcome = examine(npm, dest, c, issues, a, b, None if selected else TARGET, False)
        if selected:
            label = f"placeDep ROOT p@{selected} OK for: app@1.0.0".encode()
            if outcome != "direct" or b[2].count(label) != 1:
                raise AssertionError((c.args, dest, selected, b[2]))
        elif n > 100:
            text = f"... {n-100} more item" + ("s" if n > 101 else "")
            if b[2].count(text.encode() + b"\n") != 2:
                raise AssertionError(("truncated array", c.args, dest, b[2]))
    return len(trials)


def privacy(npm, root):
    secrets = [("token", "private-key"), ("beta", "npm_" + "x" * 36), ("latest", "https://a:hidden@example.invalid")]
    cases = []
    for (key, text), mode in product(secrets, ("--quiet", "--loglevel=silly --logfile=logs/output.log")):
        doc = {"name": "p", "versions": {}, "dist-tags": {key: text}}
        data = files({"": package("app", dependencies={"p": "1.0.0"})})
        cases.append((Case(f"ideal --ignore-scripts {mode}", files=data), serve(documents={"p": doc})))
    for i, c, issues, a, b in online(npm, root, cases, normalizer(npm, Phases)):
        key, text = secrets[i//2]
        expected = {"token": "***", "beta": "npm_***", "latest": "https://a:***@example.invalid"}[key]
        if a[:2] != (1, b"") or b[:2] != a[:2] or any(k not in ("stderr", LOG) for k, _, _ in issues):
            raise AssertionError((c.args, key, issues))
        streams = [(a[2], b[2], False)]
        if LOG in a[3]:
            left, right = a[3][LOG], b[3][LOG]
            if left[:2] != right[:2]:
                raise AssertionError((left[:2], right[:2]))
            streams.append((left[2], right[2], True))
        for x, y, file in streams:
            js = inspect(npm, c, x, TARGET, False, file)
            if (js.count(text.encode()) != (1 if file else 2) or text.encode() in y or
                    js.replace(text.encode(), expected.encode()) != y):
                raise AssertionError((c.args, key, js, y))
    return len(cases)


def check_picker(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="selection-", dir=parent))
    trials = list(matrix())
    outcomes = Counter()
    for i, c, issues, a, b in online(npm, root, [s[:2] for s in trials], normalizer(npm, Phases)):
        outcome = examine(npm, root / f"registry-{i}", c, issues, a, b, *trials[i][2:])
        outcomes[outcome] += 1
    counts = {k: outcomes[k] for k in (TARGET, EMPTY, "E403")}
    if sum(outcomes.values()) != 483 or counts != {TARGET: 245, EMPTY: 162, "E403": 38}:
        raise AssertionError(outcomes)
    wide_count = wide_checks(npm, root / "versions")
    guarded = privacy(npm, root / "privacy")
    if (wide_count, guarded) != (72, 6):
        raise AssertionError((wide_count, guarded))
    print(f"Arborist selection: {dict(outcomes)}, {wide_count} array and tag cases, {guarded} redactions at {root}.")
