"""Metadata reuse without trusting stale lock flags for installation."""

import ast
from collections import Counter
from itertools import product
import json
from pathlib import Path
import tempfile

from check_arborist_advisories import STYLES
from check_arborist_fix import Repair, check_case, requests, repair_runs, timed_repair
from check_arborist_ideal import online
from check_arborist_log import normalizer
from check_arborist_quick import posts
from check_audit_fix import BULK, alias, job, lock, pack
from check_cli import Case
from reference import BIN

LOCK = "project/package-lock.json"
ROOT = "project/package.json"
MODULES = "project/node_modules"
KINDS = (("dependencies", "dev"), ("devDependencies", "dev"), ("peerDependencies", "peer"),
         ("optionalDependencies", "optional"))
CMD = "audit --fix --ignore-scripts --max-sockets=1"


def labeled(kind, key, state):
    data = lock({"p": "1.0.0"}, kind=kind)
    raw = json.loads(data[LOCK])
    pk = raw["packages"]
    p = pk["node_modules/p"]
    p.pop(key, None)
    if state != "omitted":
        p[key] = True
    if state == "extra":
        p["optional"] = True
    if state == "different":
        pk[""][kind]["p"] = "1"
    data[LOCK] = json.dumps(raw)
    return data


def samples():
    for (kind, key), state in product(KINDS, ("kept", "extra", "omitted", "different")):
        data = labeled(kind, key, state)
        modes = ("--package-lock-only", "--dry-run", "--dry-run --save", "", "--dry-run --no-save", "--force")
        for mode, style in product(modes, ("--loglevel=info", STYLES[6])):
            c, reply = job("", data=data)
            yield Case(f"{CMD} {style} {mode}", files=c.files), reply, mode, state, kind


def labels(npm, root):
    trials = list(samples())
    outcomes = check_metadata(npm, root, trials, timed_repair)
    if not timed_repair(trials[161][0]):
        raise AssertionError(trials[161][0])
    check_metadata(npm, root / "default-engine", [trials[161], trials[97]], False)
    if sum(outcomes.values()) != 192:
        raise AssertionError(outcomes)
    return outcomes


def check_metadata(npm, root, trials, eager):
    outcomes = Counter()
    for i, c, issues, a, b in repair_runs(npm, root, [s[:2] for s in trials], eager):
        mode, state, kind = trials[i][2:]
        dest = root / f"registry-{i}"
        outcome = check_case(npm, dest, c, "1.0.0", mode, a, b)
        outcomes[outcome] += 1
        if "--dry-run" in mode:
            # The explicit save targets a hidden lock. The parent is
            # absent here, so neither project file is serialized.
            expected = initial(c, dest)
            if (any(b[3][k] != row for k, row in expected.items()) or MODULES in b[3] or
                    {k for k in b[3] if k.startswith("project/") and not k.startswith("project/logs")} != set(expected)):
                raise AssertionError((dest, mode, project(b[3]), expected))
            continue
        if state == "different" or mode == "--force":
            expected = {label for k, label in KINDS[1:] if k == kind}
        else:
            meta = json.loads(c.files[LOCK])["packages"]["node_modules/p"]
            expected = {k for k in ("dev", "peer", "optional") if meta.get(k)}
        for path in [LOCK] + ([MODULES + "/.package-lock.json"] if MODULES in b[3] else []):
            entry = json.loads(b[3][path][2])["packages"]["node_modules/p"]
            found = {k for k in ("extraneous", "dev", "peer", "optional", "devOptional") if entry.get(k)}
            if found != expected:
                raise AssertionError((dest, mode, state, kind, path, found, expected, issues))
    if sum(outcomes.values()) != len(trials):
        raise AssertionError(outcomes)
    return outcomes


def existing(npm, root):
    trials = []
    modes = ("", "--force", "--install-strategy=linked")
    for (kind, key), state, flags in product(KINDS, ("kept", "extra", "omitted", "different"), modes):
        data = labeled(kind, key, state)
        c, reply = job("", data=data)
        args = f"{CMD} --dry-run --save --loglevel=silly {flags}"
        trials.append((Case(args, files=c.files, dirs=(MODULES,)), reply))
    if len(trials) != 48:
        raise AssertionError(len(trials))
    # JS starts reify before ending audit. Parse functions eagerly in these
    # previews, retaining all raw timing assertions and stock VM controls.
    previews(npm, root, trials, eager=True)
    previews(npm, root / "default-engine", [trials[2], trials[22], trials[4], trials[46]], eager=False)
    return len(trials)


def previews(npm, root, trials, *, eager):
    results = online(npm, root, trials, normalizer(npm, Repair), eager=eager)
    if len(results) != len(trials):
        raise AssertionError((len(results), len(trials)))
    for i, c, issues, a, b in results:
        dest = root / f"registry-{i}"
        engines = [(dest / label / "engine").read_text().split() for label in ("js", "lean")]
        for flag in ("--no-lazy", "--single-threaded"):
            if (flag in engines[0]) != eager or flag in engines[1]:
                raise AssertionError(engines)
        final = requests(dest, "1.0.0", c.args)
        before = initial(c, dest)
        linked = "--install-strategy=linked" in c.args
        files = project(b[3])
        target = LOCK if linked else MODULES + "/.package-lock.json"
        expected = {LOCK, ROOT, MODULES, target}
        if (issues or a != b or a[:2] != (0, b"resolved 2 deps in <time>s\n") or set(files) != expected or
                files[ROOT] != before[ROOT] or (files[LOCK] == before[LOCK]) == linked):
            raise AssertionError((dest, c.args, issues, files))
        entries = json.loads(files[target][2])["packages"]
        if ("" in entries) != linked or entries["node_modules/p"]["version"] != final:
            raise AssertionError((dest, c.args, entries))


def mismatches():
    doc = pack("p")
    doc["versions"]["1.1.0"]["name"] = "other"
    for other, flags, style in product((True, False), ("--package-lock-only", "--dry-run", ""),
                                       ("--loglevel=silly", "--quiet", "--loglevel=info")):
        args = {"documents": {"p": doc}} if other else {"data": alias()}
        c, reply = job("", "1.0.0", **args)
        # Only an actual alias install has two independent archive
        # cache misses. Serialize their filesystem callbacks on both sides.
        env = {"UV_THREADPOOL_SIZE": "1"} if not other and not flags else {}
        yield Case(f"{CMD} {style} --force {flags}", files=c.files, env=env), reply, other, flags


def initial(c, dest):
    first = ast.literal_eval((dest / "lean/http").read_text())[0]
    server = "http://" + first[2]["host"] + "/"
    if not server.startswith("http://127.0.0.1:") or not server.endswith("/"):
        raise AssertionError((server, dest))
    return {k: ("file", 0o644, v.replace("{URL}", server).encode()) for k, v in c.files.items()}


def project(snapshot):
    return {k: v for k, v in snapshot.items() if k.startswith("project/")}


def guards(npm, root):
    trials = list(mismatches())
    for i, c, _, a, b in online(npm, root, [s[:2] for s in trials], normalizer(npm, Repair)):
        other, flags = trials[i][2:]
        dest = root / f"registry-{i}"
        js, lean = [ast.literal_eval((dest / tag / "http").read_text()) for tag in ("js", "lean")]
        before = initial(c, dest)
        if (b[:2] != (1, b"") or b[2].count(b"code: 'EAUDIT'") != 2 or
                b[2].count(b"Refusing a replacement without a matching project dependency and registry version") != 2 or
                [r[1] for r in lean] != [BULK, "/p"] or lean != js[:2] or
                posts(lean) != [{"p": ["1.0.0"]}] or project(b[3]) != before):
            raise AssertionError((c.args, dest, b[:3], project(b[3]), lean))
        paths = [r[1] for r in js]
        if other:
            if (a[:2] != (1, b"") or a[2].count(b"code: 'E404'") != 2 or project(a[3]) != before or
                    paths != [BULK, "/p", "/p", "/other"] or b"Updating other to 1.1.0" not in a[2]):
                raise AssertionError((c.args, dest, a[:3], paths))
            continue
        dry = flags == "--dry-run"
        expected = [BULK, "/p", "/p"] + ([] if dry else [BULK])
        if not flags:
            expected.extend(["/p/-/p-1.1.0.tgz", "/p/-/p-1.0.0.tgz"])
        sent = [{"p": ["1.0.0"]}] + ([] if dry else [{"p": ["1.0.0", "1.1.0"]}])
        if (a[:2] != (0, b"resolved 3 deps in <time>s\n") or paths != expected or posts(js) != sent or
                b"Updating p to 1.1.0" not in a[2] or (MODULES in a[3]) != (not flags)):
            raise AssertionError((c.args, dest, a[:3], js))
        if dry:
            if project(a[3]) != before:
                raise AssertionError((c.args, dest, project(a[3])))
        else:
            deps = {"alias": "npm:p@1.0.0", "p": "^1.1.0"}
            pk = json.loads(a[3][LOCK][2])["packages"]
            if (json.loads(a[3][ROOT][2])["dependencies"] != deps or pk[""]["dependencies"] != deps or
                    pk["node_modules/alias"]["version"] != "1.0.0" or pk["node_modules/p"]["version"] != "1.1.0"):
                raise AssertionError((c.args, dest, pk))
    if len(trials) != 18:
        raise AssertionError(len(trials))
    return len(trials)


def check_labels(npm):
    parent = BIN.parent / "arborist-raw"
    parent.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="labels-", dir=parent))
    totals = labels(npm, root)
    saved = existing(npm, root / "preview")
    rejected = guards(npm, root / "names")
    print(f"Arborist repair labels: {dict(totals)}, {saved} preview saves + 6 default VM, {rejected} rejected replacements at {root}.")
