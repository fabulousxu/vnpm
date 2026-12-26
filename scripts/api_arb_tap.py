"""Cumulative Arborist submodule tests. The independent 60-file upstream
workspace suite remains in upstream.py with its original plan check."""

from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile

from api_tap import missing_branches, sources
from api_arb_trees import check_consumers
from check_api_pack import attest_material
from check_workspace_routes import arborist_routes, record_routes
import child_runtime
import sigstore_runtime
import arb_runtime
import api_runtime
from reference import BIN, ROOT, check_temp_root, export_reference
from sigstore_runtime import digest
from upstream import full_reference, validate_links, workspace_test
from upstream_registry import fixture_registry


# Test file -> imports made directly by this test, including repeated loads.
IMPORTS = {
    "arborist/reify": (["signal-handling", "index", "arborist/index", "signal-handling", "arborist/index"] +
                       ["index"] * 12 + ["shrinkwrap"] * 3 + ["index"]),
    "arborist/rebuild": (["index", "relpath"] + ["arborist/index"] * 35 +
                         ["retire-path", "arborist/index"] * 2 + ["retire-path"] +
                         ["arborist/index"] * 17 + ["retire-path"] + ["arborist/index"] * 9),
    "arborist/build-ideal-tree": ["index"],
    "isolated-mode": ["arborist/index"],
    "arborist/validate-path": ["arborist/index"],
    "arborist/reify-patch": ["index", "arborist/index"],
    "arborist/reify-package-extensions": ["index", "package-extensions"],
    "arborist/reify-npm-extension": ["index", "npm-extension"],
    "arborist/audit": ["arborist/index"],
    "arborist/deduper": ["index"],
    "arborist/pruner": ["index"],
    "arborist/index": ["edge", "node", "link", "arborist/index"],
    "audit-report": ["audit-report", "node", "index"],
    "vuln": ["vuln", "node", "link", "edge"],
    "arborist/package-extensions": ["index", "package-extensions"],
    "patched-dependencies-resolve": ["arborist/index"],
    "get-workspace-nodes": ["arborist/index"],
    "arborist/load-actual": ["arborist/index", "node", "shrinkwrap", "arborist/index"],
    "arborist/load-virtual": ["arborist/index", "shrinkwrap", "node"],
    "index": ["index", "arborist/index", "node", "link", "edge", "shrinkwrap"],
    "unreviewed-scripts": ["unreviewed-scripts", "unreviewed-scripts"],
    "script-allowed": ["script-allowed", "script-allowed", "isolated-classes"],
    "install-scripts": ["install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts", "install-scripts"],
    "signals": ["signals"] * 3,
    "signal-handling": ["signal-handling"],
    "place-dep": ["place-dep", "can-place-dep", "node", "link", "override-set"],
    "can-place-dep": ["can-place-dep", "node"],
    "diff": ["diff", "node", "link"],
    "tracker": ["tracker"],
    "node": ["node", "override-set", "link", "shrinkwrap", "tree-check", "node", "link", "node"],
    "query-selector-all": ["query-selector-all"],
    "link": ["link", "node", "shrinkwrap"],
    "tree-check": ["tree-check", "node", "link", "edge", "tree-check"],
    "add-rm-pkg-deps": ["add-rm-pkg-deps"],
    "shrinkwrap": ["shrinkwrap", "node", "link", "calc-dep-flags", "yarn-lock"],
    "yarn-lock": ["yarn-lock", "node"],
    "printable": ["node", "link", "edge", "printable"],
    "edge": ["edge", "override-set", "node"],
    "override-set": ["override-set"],
    "package-extensions": ["package-extensions"] * 2,
    "npm-extension": ["npm-extension"] * 2,
    "case-insensitive-map": ["case-insensitive-map"],
    "debug": ["debug"] * 8,
    "inventory": ["inventory"] * 2,
    "relpath": ["relpath"],
    "spec-from-lock": ["spec-from-lock"],
    "consistent-resolve": ["consistent-resolve"],
    "from-path": ["from-path"],
    "release-age-exclude": ["release-age-exclude"],
    "dep-valid": ["dep-valid"],
    "deepest-nesting-target": ["node", "link", "deepest-nesting-target"],
    "gather-dep-set": ["gather-dep-set", "node"],
    "calc-dep-flags": ["calc-dep-flags", "node", "link"],
    "optional-set": ["optional-set", "calc-dep-flags", "node"],
    "peer-entry-sets": ["peer-entry-sets", "node"],
    "patched-dependencies": ["patched-dependencies"],
    "patch": ["patch"],
    "registry-resolved": ["node", "registry-package-name", "registry-resolved"],
    "retire-path": ["retire-path"],
    "version-from-tgz": ["version-from-tgz"],
}
MIRROR = {"debug", "inventory", "tree-check", "node", "signals", "install-scripts", "script-allowed", "unreviewed-scripts", "index"}
ADDED = ["bridge", "shared-channel", "registry", "stream", "document", "child", "pack-wire", "pack-local", "pack-git",
         "pack-registry", "pack-trust", "libnpmpack", "arb-packages", "arb-extensions", "arb-loader", "arb-paths", "arb-inventory", "arb-client", "arb-spec", "arb-lock-spec", "arb-resolution", "arb-age", "arb-validity", "arb-identity", "arb-registry", "arb-patches", "arb-patch-file", "arb-nesting", "arb-gather", "arb-optional", "arb-peer-sets", "arb-flags", "arb-overrides", "arb-edge", "arb-printable", "arb-tree-check", "arb-yarn", "arb-lock-meta", "arb-legacy-lock", "arb-lock-document", "arb-hidden-lock", "arb-lock-load", "arb-lock-edge", "arb-lock-format", "arb-legacy-write", "arb-lock-commit", "arb-lock-save", "arb-dependencies", "arb-node-flags", "arb-node-info", "arb-node-bundle", "arb-node-explain", "arb-node-bins", "arb-node-overrides", "arb-node-deps", "arb-node-relations", "arb-node-data", "arb-node-move", "arb-node-root", "arb-link", "arb-query-plan", "arb-query-match", "arb-query-updates", "arb-query-notices", "arb-query", "arb-node-fixture", "arb-tracker", "arb-realpath", "arb-isolated", "arb-diff-action", "arb-diff-scope", "arb-diff-tree", "arb-placement", "arb-place-conflict", "arb-place-prune", "arb-place", "arb-signals", "arb-packument-cache", "arb-install-scripts", "arb-script-identity", "arb-script-policy", "arb-review", "arb-constructor", "arb-workspace-set", "arb-workspace-map", "arb-manifest", "arb-workspace-disk", "arb-virtual-edges", "arb-virtual", "arb-actual-paths", "arb-actual", "arb-install-checks", "arb-ideal-settings", "arb-ideal-checks", "arb-ideal-finish", "arb-ideal-extensions", "arb-ideal-queue", "arb-ideal-init", "arb-ideal-flags", "arb-ideal-problems", "arb-ideal-updates", "arb-ideal-add", "arb-ideal-report", "arb-ideal-requests", "arb-ideal-tasks", "arb-ideal-inflate", "arb-ideal-manifest", "arb-ideal-candidate", "arb-ideal-edge", "arb-ideal-peers", "arb-ideal-placement", "arb-ideal-links", "arb-ideal-build", "arb-ideal-fetch", "arb-ideal-extract", "arb-ideal-entry", "arb-rebuild-scope", "arb-rebuild-set", "arb-rebuild-queue", "arb-bin-check", "arb-bin-file", "arb-bin-links", "arb-reify-failure", "arb-rebuild-script", "arb-rebuild-entry", "arb-isolated-graph", "arb-isolated-key", "arb-isolated-tree", "arb-reify-trees", "arb-reify-linked", "arb-reify-finish", "arb-reify-save", "arb-reify-retire", "arb-reify-path", "arb-reify-sparse", "arb-reify-link", "arb-reify-patch", "arb-reify-contents", "arb-reify-extract", "arb-reify-node", "arb-reify-unpack", "arb-reify-bundles", "arb-reify-restore", "arb-reify-build", "arb-reify-trash", "arb-reify-sweep", "arb-reify-packages", "arb-report-inventory", "arb-reify-entry", "arb-report-request", "arb-report-item", "arb-report-choice", "arb-report-graph", "arb-report-range", "arb-report-cache", "arb-report-calculator", "arb-report-load", "arb-reify-public", "arb-lock-string", "arb-prune", "arb-dedupe", "arb-audit", "arb-global-bin"]


def raw_coverage(workspace):
    return {file.name: hashlib.sha256(file.read_bytes()).digest()
            for file in (workspace / ".nyc_output").glob("*.json")}


def baseline(target, workspace, node, env):
    # The actual Node and Edge classes construct graphs passed to our
    # registry adapter. Exercise all their tests before adapters exist.
    if raw_coverage(workspace):
        raise AssertionError("dirty Arborist coverage directory")
    report = workspace_test(target, node, env, "arborist", fixtures=True)
    if not re.search(rb"^All files(?:\s*\|\s*100){4}\s*\|", report, re.MULTILINE):
        raise AssertionError("incomplete reference Arborist coverage")
    records = raw_coverage(workspace)
    if not records:
        raise AssertionError("missing reference coverage records")
    return records, report


def assertions(report, entry, total):
    lines = report.splitlines()
    start = b"# Subtest: " + os.fsencode(entry)
    if lines.count(start) != 1:
        raise AssertionError(("expected one TAP section", start))
    rows = []
    for line in lines[lines.index(start) + 1:]:
        if line and not line.startswith(b" "):
            break
        if re.match(rb"^ +(?:# Subtest: |(?:not )?ok [0-9]+(?: |$)|1\.\.[0-9]+)", line):
            rows.append(re.sub(rb" # time=[0-9]+(?:\.[0-9]+)?ms$", b"", line))
    if (not rows or rows[-1] != b"    1.." + str(total).encode() or
            any(row.lstrip().startswith(b"not ok ") for row in rows)):
        raise AssertionError(("unexpected TAP subtests", start, rows[-2:]))
    return rows


def compare_assertions(reference, candidate, workspace, tests):
    # The original spies issue assertions inside injected callbacks. Match
    # each TAP result and nested plan in order, including the callback
    # assertions. Both complete stdout streams are retained by the caller.
    for file, total in tests.items():
        expected = assertions(reference, file, total)
        received = assertions(candidate, workspace / file, total)
        if expected != received:
            start = next((i for i, pair in enumerate(zip(expected, received))
                          if pair[0] != pair[1]), min(len(expected), len(received)))
            raise AssertionError(("different TAP assertions", file, start,
                                  expected[start:start+3], received[start:start+3]))
        print(f"Arborist nested TAP: {file} {len(received)} rows, {total} subtests.")


def check_rebuild_mocks(rows):
    counts = Counter(row[0] for row in rows)
    mocks = [row for row in rows if row[0] == "mock"]
    keys = Counter(k for row in mocks for k in row[3])
    if (counts != {"mock": 63, "manifest": 10, "extract": 17, "script": 29, "descriptor": 6, "io": 3} or
            [r[1] for r in mocks] != list(range(1, 64)) or
            any(r[2] != "../../lib/arborist/index.js" for r in mocks) or
            keys != {"@npmcli/run-script": 60, "pacote": 11, "node:fs/promises": 3}):
        raise AssertionError(("rebuild mocks", rows))
    for row in rows:
        if row[0] != "mock":
            key = {"script": "@npmcli/run-script", "manifest": "pacote", "extract": "pacote",
                   "io": "node:fs/promises", "descriptor": "node:fs/promises"}[row[0]]
            if key not in mocks[row[1] - 1][3]:
                raise AssertionError(("call without matching mock", row))
    events = Counter(row[2] for row in rows if row[0] == "script")
    if events != {"install": 17, "postinstall": 5, "prepare": 4, "preinstall": 3}:
        raise AssertionError(("unexpected rebuild lifecycle", events))
    if [row[2:] for row in rows if row[0] == "io"] != [
            ["lstat", "ENOENT"], ["lstat", "EACCES"], ["rm", "EACCES"]]:
        raise AssertionError(("missing link inspection or rollback error", rows))
    print(f"Arborist rebuild mocks: {dict(counts)}.")


def creation_events(rows):
    # Derive the number of EEXIST responses independently of the error
    # log. One concurrent call creates a given directory. All other
    # overlapping calls must observe the same inode and report EEXIST.
    pending, probes, faults = {}, [], []
    winners = defaultdict(list)
    completed = []
    number = 0
    for index, row in enumerate(rows):
        if row[0] == "start":
            _, owner, request, path = row
            number += 1
            if (request != number or owner not in {1, 2, *range(4, 15)} or
                    not path.startswith("/") or ".." in Path(path).parts):
                raise AssertionError(("unexpected directory attempt", row))
            pending[request] = owner, path, index
        elif row[0] in {"fault", "directory"}:
            _, owner, request, *detail = row
            source, path, begin = pending.pop(request)
            if owner != source:
                raise AssertionError(("changed directory owner", row, source))
            if row[0] == "fault":
                faults.append((owner, *detail))
                if rows[index+1] != ["io", owner, "mkdir", *detail]:
                    raise AssertionError(("unreported injected failure", row))
            else:
                created, dev, inode = detail
                if type(created) is not bool or not dev.isdecimal() or int(inode) <= 0:
                    raise AssertionError(("missing directory identity", row))
                key = owner, path, dev, inode
                if created:
                    winners[key].append((begin, index))
                probes.append((key, begin, index, created))
        else:
            completed.append(row)
    if pending or not probes or faults != [(1, "poop"), (1, "poop")]:
        raise AssertionError(("missing directory attempts", pending, len(probes), faults))
    owners = Counter()
    for key, begin, end, created in probes:
        owner, path, dev, inode = key
        same = [(a, b) for a, b in winners[key] if a < end and begin < b]
        if len(same) != 1:
            raise AssertionError(("expected one concurrent creator", owner, path, begin, end, same))
        if not created:
            owners[owner] += 1
            if rows[end+1] != ["io", owner, "mkdir", "EEXIST"]:
                raise AssertionError(("unreported directory collision", owner, path, end))
    if not owners:
        raise AssertionError("no overlapping directory creation")
    print(f"Arborist reify directories: {number} calls, {sum(owners.values())} collisions, {len(faults)} faults.")
    return completed, owners


def check_reify_mocks(rows, creators):
    # Track every direct mock. The archive wrapper delegates real tarballs
    # and handles the four synthetic Git URLs itself. Other extract mocks
    # assert on the caller's options without fetching anything.
    counts = Counter(row[0] for row in rows)
    fs = ["node:fs/promises", "@npmcli/fs"]
    debug = "../../lib/debug.js"
    expected = [["../..", fs + ["../../lib/signal-handling.js", debug]],
                ["../../lib/arborist", fs + ["pacote"]],
                ["../../lib/arborist", ["pacote"]]] + [["../..", fs + [debug, "pacote"]]] * 11
    mocks = [row[1:] for row in rows if row[0] == "mock"]
    if mocks != [[i, *row] for i, row in enumerate(expected, 1)]:
        raise AssertionError(("reify mocks", mocks))
    extracts = Counter(row[1] for row in rows if row[0] == "extract")
    forwards = [row[1:] for row in rows if row[0] == "forward"]
    if (extracts != dict(enumerate([1, 21, 1, 1, 1] + [3, 2] * 4, 2)) or
            forwards != [[3]] * 17 or [row for row in rows if row[0] == "fixture"] != [["fixture"]] * 3):
        raise AssertionError(("reify extraction", extracts, forwards, rows))
    errors = Counter(tuple(row[1:]) for row in rows if row[0] == "io")
    overlaps = {(owner, "mkdir", "EEXIST"): count for owner, count in creators.items()}
    total = 19 + sum(creators.values())
    if errors != {**overlaps, (1, "mkdir", "poop"): 2, (1, "rm", "rm fail"): 4, (1, "rename", "rename fail"): 1,
                  (1, "rename", "some other error"): 2, (1, "rename", "EEXIST"): 2,
                  (1, "rename", "ENOTEMPTY"): 2, (1, "rename", "ENOENT"): 6}:
        raise AssertionError(("reify filesystem errors", errors, rows))
    if counts != {"mock": 14, "extract": 45, "forward": 17, "fixture": 3, "io": total}:
        raise AssertionError(("unexpected reify events", rows))
    print(f"Arborist reify mocks: {dict(counts)}.")


def check_creation_examples():
    # Reproduce the first observed collision schedule deterministically.
    # Vary completion order. In a real run this comes from the simultaneous
    # attempts on a particular inode, not the number of error messages.
    rows = []
    seq = 0
    for owner, siblings in [(1, 16), (12, 1), (14, 1)]:
        attempts = range(seq+1, seq+siblings+2)
        rows.extend(["start", owner, i, f"/dir-{owner}"] for i in attempts)
        for i in reversed(attempts):
            created = i == (attempts.start if owner == 1 else attempts.stop-1)
            rows.append(["directory", owner, i, created, "1", str(owner)])
            if not created:
                rows.append(["io", owner, "mkdir", "EEXIST"])
        seq += siblings + 1
    for i in range(2):
        seq += 1
        rows.extend([["start", 1, seq, "/bad"], ["fault", 1, seq, "poop"], ["io", 1, "mkdir", "poop"]])
    errors, overlaps = creation_events(rows)
    if (overlaps != {1: 16, 12: 1, 14: 1} or 19 + sum(overlaps.values()) != 37 or
            Counter(tuple(row[1:]) for row in errors) != {
                (1, "mkdir", "EEXIST"): 16, (12, "mkdir", "EEXIST"): 1, (14, "mkdir", "EEXIST"): 1,
                (1, "mkdir", "poop"): 2}):
        raise AssertionError(("recorded directory schedule", overlaps, errors))
    # Corrupt a successful record, the identities or the failure event.
    i = next(i for i, row in enumerate(rows) if row[0] == "directory")
    for key, replacement in [(i, ["directory", 1, 17, True, "1", "1"]),
                             (i, ["directory", 1, 17, False, "1", "2"]),
                             (i, ["directory", 1, 17, False, "2", "1"]),
                             (i, ["directory", 2, 17, False, "1", "1"]),
                             (i+1, ["io", 1, "mkdir", "ENOENT"]),
                             (i-1, ["start", 1, 17, "/other"])]:
        try:
            creation_events(rows[:key] + [replacement] + rows[key+1:])
        except AssertionError:
            continue
        raise AssertionError(("accepted inconsistent directory trace", key, replacement))


def check_adapter_coverage(workspace, staging, previous, required):
    # Only NEW reports can supply adapter hits. Aggregate every statement,
    # function and branch separately by absolute filename. An original file
    # with the same basename must never satisfy an adapter assertion.
    records = raw_coverage(workspace)
    if not previous.items() <= records.items():
        raise AssertionError("reference coverage changed")
    found, counts = set(), {}
    for name in records.keys() - previous.keys():
        raw = workspace / ".nyc_output" / name
        for file, entry in json.loads(raw.read_bytes()).items():
            path = Path(file)
            if not path.is_relative_to(staging):
                continue
            found.add(path)
            for field in ("s", "f", "b"):
                for key, values in entry[field].items():
                    for i, number in enumerate(values if field == "b" else [values]):
                        point = (file, field, key, i)
                        counts[point] = counts.get(point, 0) + number
    missing = set(map(Path, required)) - found
    uncovered = [key for key, n in counts.items() if not n]
    if missing or uncovered or not counts:
        raise AssertionError(("incomplete independent adapter coverage", missing, uncovered))
    print(f"Arborist adapter-only coverage: {len(found)} files, {len(counts)} counters.")


# Track calls in the original test processes, independently of coverage
# from the baseline and the additional tests.
PUBLIC = {
    "test/isolated-mode.js": ("return ideal.run(this, this.#ideal, options)", 88),
    "test/arborist/reify-package-extensions.js": ("return ideal.run(this, this.#ideal, options)", 15),
    "test/arborist/reify-npm-extension.js": ("return ideal.run(this, this.#ideal, options)", 22),
    "test/arborist/index.js": ("return this.idealTree.meta.toString(options)", 4),
    "test/get-workspace-nodes.js": ("return workspaces.nodes(tree, names)", 4),
    "test/patched-dependencies-resolve.js": ("return ideal.run(this, this.#ideal, options)", 14),
    "test/arborist/package-extensions.js": ("return ideal.run(this, this.#ideal, options)", 10),
}


def public_calls(workspace, module, before, log):
    rows = [json.loads(line) for line in log.read_text().splitlines()]
    owners = dict(rows)
    if len(owners) != len(rows) or sorted(owners.values()) != sorted(PUBLIC):
        raise AssertionError(("unexpected public API processes", rows))
    reports = workspace / ".nyc_output"
    source = module / "arborist/index.js"
    lines = source.read_text().splitlines()
    hits = {}
    for name in raw_coverage(workspace).keys() - before.keys():
        meta = json.loads((reports / "processinfo" / name).read_bytes())
        test = owners.get(meta["pid"])
        if not test:
            continue
        statement, required = PUBLIC[test]
        where = [i for i, text in enumerate(lines, 1) if text.strip() == statement]
        if len(where) != 1:
            raise AssertionError(("missing public method", test, statement))
        record = json.loads((reports / name).read_bytes())[str(source)]
        count = sum(record["s"][key] for key, point in record["statementMap"].items()
                    if point["start"]["line"] == where[0])
        if test in hits or count != required:
            raise AssertionError(("public method execution", test, count, required))
        hits[test] = count
    if set(hits) != set(PUBLIC):
        raise AssertionError(("missing public API reports", hits))
    print(f"Arborist public calls: {dict(sorted(hits.items()))}.")


def run(target, node, env):
    workspace = target / "workspaces/arborist"
    before = sources(workspace)
    check_creation_examples()
    previous, reference = baseline(target, workspace, node, env)
    if sources(workspace) != before:
        raise AssertionError("changed reference Arborist sources")
    evidence = target.parent / "arborist-entry.jsonl"
    staging = workspace / "vnpm-adapter"
    shared = ROOT / "workspaces"
    module = staging / "workspaces/arborist/lib"
    export = target.parent / 'source'
    export_reference(export)
    provider = arb_runtime.install(export, staging / '.lake/build')
    registry = api_runtime.install(export, staging / '.lake/build')
    child = child_runtime.install(export, staging / '.lake/build')
    trust = sigstore_runtime.install(export, staging / '.lake/build')
    fixture_data = target.parent / "arborist-pack-tuf.json"
    fixture_data.write_text(json.dumps(attest_material(export)))
    archive = "test/fixtures/git-test.tgz"
    sample = target / "workspaces/libnpmpack" / archive
    if (workspace / archive).exists() or (workspace / archive).is_symlink() or sample.is_symlink():
        raise AssertionError("unexpected Arborist supplementary archive path")
    shutil.copyfile(sample, workspace / archive)
    before[archive] = hashlib.sha256(sample.read_bytes()).hexdigest()
    tracked = {}
    for source in [*shared.glob("*.cjs"), *((shared / "libnpmpack").rglob("*.js")),
                   shared / "libnpmpack/package.json", BIN / "vnpm", *((shared / "arborist").rglob("*.js")),
                   shared / "arborist/package.json", BIN / "vnpm-api"]:
        dest = staging / source.relative_to(ROOT)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, dest)
        tracked[dest] = hashlib.sha256(source.read_bytes()).digest()
    original = {f"test/{name}.js": requests for name, requests in IMPORTS.items()}
    if not original.keys() <= before.keys():
        raise AssertionError("missing Arborist test sources")
    # Cwd checks and t.mock depend on the physical relationship between
    # test/ and lib/. Copy bytes unchanged alongside the tested module.
    mirror = []
    snapshots = {}
    snapshot_log = target.parent / "arborist-snapshots.jsonl"
    fixture = "test/fixtures/utils.js"
    path = module.parent / fixture
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("xb") as handle:
        handle.write((workspace / fixture).read_bytes())
    tracked[path] = bytes.fromhex(before[fixture])
    for name in sorted(MIRROR):
        source = f"test/{name}.js"
        dest = module.parent / source
        dest.parent.mkdir(parents=True, exist_ok=True)
        with dest.open("xb") as handle:
            handle.write((workspace / source).read_bytes())
        tracked[dest] = bytes.fromhex(before[source])
        snapshot = f"tap-snapshots/{source}.test.cjs"
        if snapshot in before:
            snapshots[str(dest)] = [str(workspace / source), str(workspace / snapshot)]
        mirror.append(str(dest.relative_to(workspace)))
        original[mirror[-1]] = original.pop(source)
    for source in ("test/arborist/reify.js", "test/arborist/rebuild.js", "test/arborist/build-ideal-tree.js", "test/arborist/load-virtual.js", "test/arborist/load-actual.js", "test/vuln.js",
                   "test/audit-report.js", "test/arborist/pruner.js", "test/arborist/deduper.js", "test/arborist/audit.js"):
        snapshot = f"tap-snapshots/{source}.test.cjs"
        if source not in original or snapshot not in before:
            raise AssertionError(f"missing Arborist snapshot or test for {source}")
        entry = str(workspace / source)
        snapshots[entry] = [entry, str(workspace / snapshot)]
    entries = {f"../lib/{name}.js": str(module / (name + ".js"))
               for requests in original.values() for name in requests}
    expected = [{"test": file, "request": f"../lib/{name}.js", "adapter": str(module / (name + ".js"))}
                for file, requests in original.items() for name in requests]
    expected.append({"test": "../../mock-registry/lib/index.js", "request": "@npmcli/arborist",
                     "adapter": str(module / "index.js")})
    registry_tests = ["test/arborist/reify.js", "test/arborist/rebuild.js", "test/arborist/build-ideal-tree.js", "test/audit-report.js", "test/arborist/pruner.js", "test/arborist/deduper.js",
                      "test/arborist/audit.js", "test/arborist/reify-package-extensions.js",
                      "test/arborist/reify-npm-extension.js", "test/arborist/reify-patch.js"]
    registry_log = target.parent / "registry-arborist.jsonl"
    for test in registry_tests:
        if test not in original:
            raise AssertionError(("missing registry consumer", test))
        expected.append({"test": "../../mock-registry/lib/index.js", "request": "@npmcli/arborist",
                         "adapter": str(module / "index.js")})
    if str(module.parent / "test/signals.js") not in snapshots:
        raise AssertionError("missing signals snapshots")
    if str(module.parent / "test/node.js") not in snapshots:
        raise AssertionError("missing Node snapshots")
    if len(original) != len(IMPORTS) or len(set(mirror)) != len(MIRROR):
        raise AssertionError("incomplete Arborist test mirror")
    fixture = "test/fixtures/vnpm-inject.cjs"
    script = ROOT / "scripts/js/tap-inject.cjs"
    with (workspace / fixture).open("xb") as handle:
        handle.write(script.read_bytes())
    before[fixture] = hashlib.sha256(script.read_bytes()).hexdigest()
    files = list(original)
    for name in ADDED:
        test = f"test/vnpm-{name}.js"
        source = ROOT / "scripts/js" / f"tap-{name}.cjs"
        with (workspace / test).open("xb") as handle:
            handle.write(source.read_bytes())
        before[test] = hashlib.sha256(source.read_bytes()).hexdigest()
        files.append(test)
    # Four existing fixtures use the reference loader to supply trees to
    # the module under test. Verify their identities separately, preserving
    # every existing adapter import and all original assertions.
    tree_loads = {f"test/{name}.js": str(workspace / "lib" / filename) for name, filename in (
        ("diff", "arborist/index.js"), ("query-selector-all", "index.js"),
        ("yarn-lock", "arborist/index.js"), ("shrinkwrap", "arborist/index.js"),
    )}
    fixture_log = target.parent / "arborist-fixtures.jsonl"
    direct_mock_log = target.parent / "arborist-direct-mocks.jsonl"
    direct_mocks = {str(workspace / "test/arborist/load-actual.js"): [str(module / "tree-check.js")]}
    direct_tests = ["test/arborist/validate-path.js", "test/arborist/reify-patch.js"]
    if not set(direct_tests) <= original.keys():
        raise AssertionError("missing direct Arborist test")
    patch = str(workspace / "test/arborist/reify-patch.js")
    script_runner = str(staging / "workspaces/run-script.cjs")
    direct_aliases = {patch: {"@npmcli/run-script": script_runner}}
    direct_mocks[patch] = [script_runner]
    # The original test assigns its spies to pacote.extract. Redirect only
    # this import to the actual object read by the candidate builder.
    ideal = str(workspace / "test/arborist/build-ideal-tree.js")
    archive_reader = str(staging / "workspaces/arb-ideal-extract.cjs")
    direct_aliases[ideal] = {"pacote": archive_reader}
    direct_mocks[ideal] = [archive_reader]
    reify = str(workspace / "test/arborist/reify.js")
    rebuild = str(workspace / "test/arborist/rebuild.js")
    archive_log = target.parent / "arborist-archives.jsonl"
    public_log = target.parent / "arborist-public.jsonl"
    if not PUBLIC.keys() <= original.keys():
        raise AssertionError("missing public API test")
    route = {"publicTests": list(PUBLIC), "publicLog": str(public_log),
             "registryTests": registry_tests, "registryLog": str(registry_log),
             "attest": str(fixture_data), "workspace": str(workspace), "entries": entries, "evidence": str(evidence),
             "treeLoads": tree_loads, "fixtureLog": str(fixture_log),
             "tests": list(original), "mocks": {},
             "arboristMocks": {"@npmcli/node-gyp": str(staging / "workspaces/arb-gyp.cjs"),
                               "npm-package-arg": str(staging / "workspaces/arb-script-parse.cjs")},
             "arborist": mirror, "directMocks": direct_mocks, "directMockLog": str(direct_mock_log),
             "directTests": direct_tests, "directAliases": direct_aliases,
             "archiveMocks": {key: str(staging / "workspaces") for key in (rebuild, reify)},
             "forwardArchives": [reify], "archiveLog": str(archive_log),
             "snapshots": snapshots, "snapshotLog": str(snapshot_log)}
    runner = ROOT / "scripts/js/api-tap.cjs"
    passed = dict(env, NODE_OPTIONS=f'--require "{runner}"', VNPM_API_TAP=json.dumps(route))
    # ProcessDB.expunge removes earlier counters with the same test ID,
    # even with --no-clean. Absolute names give this run distinct IDs for
    # exactly the same files without touching their snapshots or assertions.
    # Only the direct, non-mirrored files already ran. Keep TAP's standard
    # relative test paths for the first run of every other file.
    invocations = [str(workspace / name) if name in original and name not in mirror else name
                   for name in files]
    args = [node, ".", "test", "--ignore-scripts", "--workspace", "workspaces/arborist",
            "--", "--jobs=6", "--nyc-arg=--no-clean", *invocations]
    with fixture_registry(target, env) as fixture:
        passed["NODE_EXTRA_CA_CERTS"] = fixture["NODE_EXTRA_CA_CERTS"]
        passed["NODE_OPTIONS"] = fixture["NODE_OPTIONS"] + " " + passed["NODE_OPTIONS"]
        result = subprocess.run(args, cwd=target, env=passed, timeout=1500, stdout=subprocess.PIPE)
        artifacts = ROOT / ".lake/build/differential"
        artifacts.mkdir(parents=True, exist_ok=True)
        traces = Path(tempfile.mkdtemp(prefix="arborist-tap-", dir=artifacts))
        (traces / "reference.tap").write_bytes(reference)
        (traces / "candidate.tap").write_bytes(result.stdout)
        for log in (archive_log, evidence, snapshot_log, registry_log, direct_mock_log, fixture_log, public_log):
            if log.is_file():
                shutil.copyfile(log, traces / log.name)
        print(f"Arborist adapter traces at {traces}.", flush=True)
        sys.stdout.buffer.write(result.stdout)
        sys.stdout.buffer.flush()
    validate_links(target)
    if digest(child) != child_runtime.EXPECTED or digest(trust) != sigstore_runtime.EXPECTED:
        raise AssertionError('changed shared archive transport')
    if digest(registry) != api_runtime.EXPECTED:
        raise AssertionError('changed registry support files')
    if digest(provider) != arb_runtime.EXPECTED:
        raise AssertionError('changed hosted Git support files')
    if before != sources(workspace):
        raise AssertionError("changed Arborist tests, fixtures or snapshots")
    for path, checksum in tracked.items():
        if hashlib.sha256(path.read_bytes()).digest() != checksum:
            raise AssertionError(f"changed adapter {path}")
    reads = [json.loads(line) for line in snapshot_log.read_text().splitlines()]
    if sorted(reads) != sorted(snapshots.values()):
        raise AssertionError(("unexpected Arborist snapshot loads", reads, snapshots))
    registry_calls = [json.loads(line) for line in registry_log.read_text().splitlines()]
    if sorted(registry_calls) != sorted([test, str(module / "index.js")] for test in registry_tests):
        raise AssertionError(("unexpected registry consumer imports", registry_calls))
    resolved_mocks = [json.loads(line) for line in direct_mock_log.read_text().splitlines()]
    if sorted(resolved_mocks) != sorted([test, path] for test, paths in direct_mocks.items() for path in paths):
        raise AssertionError(("unexpected Arborist mock paths", resolved_mocks, direct_mocks))
    injections = [json.loads(line) for line in archive_log.read_text().splitlines()]
    if {row[0] for row in injections} != {rebuild, reify}:
        raise AssertionError(("unexpected mock owner", injections))
    check_rebuild_mocks([row[1:] for row in injections if row[0] == rebuild])
    check_reify_mocks(*creation_events([row[1:] for row in injections if row[0] == reify]))
    fixtures = [json.loads(line) for line in fixture_log.read_text().splitlines()]
    if sorted(fixtures) != sorted([test, path] for test, path in tree_loads.items()):
        raise AssertionError(("unexpected reference fixture loaders", fixtures))
    calls = [json.loads(line) for line in evidence.read_text().splitlines()]
    if sorted(calls, key=lambda c: c["test"]) != sorted(expected, key=lambda c: c["test"]):
        raise AssertionError((calls, expected))
    lines = result.stdout.splitlines()
    plans = [int(line[3:]) for line in lines if re.fullmatch(rb"1\.\.[0-9]+", line)]
    paths = [line.split(b" - ", 1)[1].split(b" #")[0].decode() for line in lines
             if re.match(rb"^ok [0-9]+ - ", line)]
    if result.returncode or not any(re.match(rb"^All files(?:\s*\|\s*100){4}\s*\|", line) for line in lines):
        missing_branches(workspace)
        result.check_returncode()
        raise AssertionError("incomplete Arborist adapter coverage")
    if sorted(paths) != sorted(invocations) or plans != [len(files)] or b"SKIP no tests found" in result.stdout:
        raise AssertionError((paths, plans, files))
    compare_assertions(reference, result.stdout, workspace, {
        "test/arborist/build-ideal-tree.js": 142,
        "test/arborist/rebuild.js": 66,
        "test/arborist/reify.js": 114,
        "test/isolated-mode.js": 59,
    })
    for file in {Path(path).name for path in entries.values()}:
        if not any(re.match(rb"^\s*" + re.escape(file.encode()) + rb"(?:\s*\|\s*100){4}\s*\|", line)
                   for line in lines):
            raise AssertionError(f"missing full JS coverage for {file}")
    check_adapter_coverage(workspace, staging, previous,
                           [*entries.values(), module / "tree-check.js", module / "override-resolves.js",
                            staging / "workspaces/libnpmpack/lib/index.js",
                            *(staging / "workspaces").glob("pack-*.cjs"),
                            staging / "workspaces/arb-lock-meta.cjs", staging / "workspaces/arb-legacy-lock.cjs",
                            staging / "workspaces/arb-lock-document.cjs", staging / "workspaces/json-parse-error.cjs",
                            staging / "workspaces/arb-hidden-lock.cjs", module / "shrinkwrap.js",
                            staging / "workspaces/arb-lock-edge.cjs", staging / "workspaces/arb-lock-format.cjs",
                            staging / "workspaces/arb-legacy-write.cjs", staging / "workspaces/arb-lock-commit.cjs",
                            staging / "workspaces/document.cjs", staging / "workspaces/arb-lock-save.cjs",
                            module / "reset-dep-flags.js", staging / "workspaces/arb-node-flags.cjs",
                            staging / "workspaces/arb-node-info.cjs",
                            staging / "workspaces/arb-node-slots.cjs", staging / "workspaces/arb-node-bundle.cjs",
                            staging / "workspaces/arb-node-explain.cjs",
                            staging / "workspaces/arb-node-bins.cjs",
                            staging / "workspaces/arb-node-overrides.cjs",
                            staging / "workspaces/arb-node-deps.cjs",
                            staging / "workspaces/arb-node-relations.cjs",
                            staging / "workspaces/arb-node-data.cjs",
                            staging / "workspaces/arb-node-move.cjs",
                            staging / "workspaces/arb-node-root.cjs", module / "node.js",
                            staging / "workspaces/arb-query-plan.cjs",
                            staging / "workspaces/arb-query-match.cjs",
                            staging / "workspaces/arb-query-updates.cjs",
                            staging / "workspaces/arb-query-notices.cjs",
                            staging / "workspaces/pack-response.cjs", staging / "workspaces/packument.cjs",
                            staging / "workspaces/registry.cjs", module.parent / "test/fixtures/utils.js",
                            module / "realpath.js", module / "isolated-classes.js",
                            staging / "workspaces/arb-diff-action.cjs",
                            staging / "workspaces/arb-diff-scope.cjs",
                            staging / "workspaces/arb-placement.cjs",
                            staging / "workspaces/arb-place-conflict.cjs",
                            staging / "workspaces/arb-place-prune.cjs", module / "packument-cache.js",
                            staging / "workspaces/arb-gyp.cjs", staging / "workspaces/arb-script-client.cjs",
                            staging / "workspaces/arb-script-identity.cjs",
                            staging / "workspaces/arb-script-parse.cjs",
                            staging / "workspaces/arb-workspace-set.cjs",
                            staging / "workspaces/arb-workspace-map.cjs",
                            staging / "workspaces/arb-manifest.cjs",
                            staging / "workspaces/arb-workspace-disk.cjs",
                            staging / "workspaces/arb-virtual-edges.cjs",
                            module / "arborist/load-virtual.js",
                            staging / "workspaces/arb-actual-paths.cjs",
                            staging / "workspaces/arb-actual-project.cjs",
                            staging / "workspaces/arb-actual-scan.cjs",
                            module / "arborist/load-actual.js",
                            staging / "workspaces/arb-install-checks.cjs",
                            staging / "workspaces/arb-ideal-settings.cjs",
                            staging / "workspaces/arb-ideal-checks.cjs",
                            staging / "workspaces/arb-ideal-finish.cjs",
                            staging / "workspaces/arb-ideal-extensions.cjs",
                            staging / "workspaces/arb-ideal-queue.cjs",
                            staging / "workspaces/arb-ideal-init.cjs",
                            staging / "workspaces/arb-ideal-flags.cjs",
                            staging / "workspaces/arb-ideal-problems.cjs",
                            staging / "workspaces/arb-ideal-updates.cjs",
                            staging / "workspaces/arb-ideal-add.cjs",
                            staging / "workspaces/arb-ideal-report.cjs",
                            staging / "workspaces/arb-ideal-requests.cjs",
                            staging / "workspaces/arb-ideal-tasks.cjs",
                            staging / "workspaces/arb-ideal-inflate.cjs",
                            staging / "workspaces/arb-ideal-manifest.cjs",
                            staging / "workspaces/arb-ideal-candidate.cjs",
                            staging / "workspaces/arb-ideal-edge.cjs",
                            staging / "workspaces/arb-ideal-peers.cjs",
                            staging / "workspaces/arb-ideal-placement.cjs",
                            staging / "workspaces/arb-ideal-links.cjs",
                            staging / "workspaces/arb-ideal-build.cjs",
                            staging / "workspaces/arb-ideal-fetch.cjs",
                            staging / "workspaces/arb-ideal-extract.cjs",
                            staging / "workspaces/arb-ideal-entry.cjs",
                            staging / "workspaces/arb-ideal-session.cjs",
                            staging / "workspaces/calls.cjs", staging / "workspaces/channel.cjs",
                            staging / "workspaces/arb-rebuild-scope.cjs",
                            staging / "workspaces/arb-rebuild-set.cjs",
                            staging / "workspaces/arb-rebuild-queue.cjs",
                            staging / "workspaces/arb-bin-check.cjs",
                            staging / "workspaces/arb-bin-file.cjs",
                            staging / "workspaces/arb-bin-links.cjs",
                            module / "arborist/rebuild.js",
                            module / "arborist/reify.js", staging / "workspaces/arb-reify-failure.cjs",
                            staging / "workspaces/arb-rebuild-script.cjs",
                            staging / "workspaces/arb-isolated-graph.cjs",
                            staging / "workspaces/arb-isolated-key.cjs",
                            module / "arborist/isolated-reifier.js",
                            staging / "workspaces/arb-isolated-tree.cjs",
                            staging / "workspaces/arb-reify-trees.cjs",
                            staging / "workspaces/arb-reify-linked.cjs",
                            staging / "workspaces/arb-reify-finish.cjs",
                            staging / "workspaces/arb-reify-save.cjs",
                            staging / "workspaces/arb-reify-retire.cjs",
                            staging / "workspaces/arb-reify-path.cjs",
                            staging / "workspaces/arb-reify-sparse.cjs",
                            staging / "workspaces/arb-reify-link.cjs",
                            staging / "workspaces/arb-reify-patch.cjs",
                            staging / "workspaces/arb-reify-contents.cjs",
                            staging / "workspaces/arb-reify-extract.cjs",
                            staging / "workspaces/arb-reify-node.cjs",
                            staging / "workspaces/arb-reify-unpack.cjs",
                            staging / "workspaces/arb-reify-bundles.cjs",
                            staging / "workspaces/arb-reify-restore.cjs",
                            staging / "workspaces/arb-reify-build.cjs",
                            staging / "workspaces/arb-reify-trash.cjs",
                            staging / "workspaces/arb-reify-sweep.cjs",
                            staging / "workspaces/arb-reify-packages.cjs",
                            staging / "workspaces/arb-report-inventory.cjs", module / "audit-report.js",
                            staging / "workspaces/arb-reify-entry.cjs",
                            staging / "workspaces/arb-report-request.cjs",
                            staging / "workspaces/arb-report-choice.cjs",
                            staging / "workspaces/arb-report-graph.cjs",
                            staging / "workspaces/arb-report-range.cjs",
                            staging / "workspaces/arb-report-cache.cjs",
                            staging / "workspaces/arb-report-calculator.cjs",
                            staging / "workspaces/arb-global-bin.cjs"])
    public_calls(workspace, module, previous, public_log)
    print(f"Arborist snapshots: {len(reads)} original snapshot files loaded.")
    print(f"Arborist adapter: {len(original)} upstream files, {len(ADDED)} supplementary, "
          f"{len(calls)} imports and {len(before)} source digests checked.", flush=True)
    check_consumers(target, node, env, module, entries, tree_loads, before, tracked, raw_coverage)
    if digest(child) != child_runtime.EXPECTED or digest(trust) != sigstore_runtime.EXPECTED:
        raise AssertionError('changed shared archive transport after tree consumer tests')
    if digest(registry) != api_runtime.EXPECTED or digest(provider) != arb_runtime.EXPECTED:
        raise AssertionError("changed runtime files after tree consumer tests")
    record_routes(workspace, result.stdout, calls, arborist_routes(IMPORTS),
                  [f"test/vnpm-{name}.js" for name in ADDED], before,
                  mirrors={f"test/{name}.js" for name in MIRROR}, registry_loads=1 + len(registry_tests))


if __name__ == "__main__":
    if [name for _, name in socket.if_nameindex()] != ["lo"]:
        os.execv("/bin/bash", ["bash", str(ROOT / "scripts/loopback.sh"), sys.executable,
                                str(Path(__file__).resolve())])
    with tempfile.TemporaryDirectory(prefix="vnpm-api-arborist-", dir=check_temp_root()) as temp:
        run(*full_reference(Path(temp)))
