"""Repeat the original tree consumers with vnpm providing the fixture trees too."""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

from api_tap import sources
from reference import ROOT
from upstream import validate_links

# Keep import order including both the entry point and each consumer.
CONSUMERS = {
    "diff": ["diff", "node", "link", "arborist/index"],
    "query-selector-all": ["index", "query-selector-all"],
    "yarn-lock": ["yarn-lock", "arborist/index", "node"],
    "shrinkwrap": ["shrinkwrap", "node", "link", "calc-dep-flags", "arborist/index", "yarn-lock"],
}


def check_consumers(target, node, env, module, entries, tree_loads, before, tracked, raw_coverage):
    workspace = target / "workspaces/arborist"
    previous = raw_coverage(workspace)
    if not previous or {f"test/{name}.js" for name in CONSUMERS} != set(tree_loads):
        raise AssertionError("unaccounted Arborist fixture readers")
    evidence = target.parent / "arborist-consumers.jsonl"
    reads = target.parent / "arborist-consumer-snapshots.jsonl"
    pids = target.parent / "arborist-consumer-processes.jsonl"
    twins, snapshots, expected = [], {}, []
    verified = dict(before)
    for name, imports in CONSUMERS.items():
        original = f"test/{name}.js"
        twin = f"test/vnpm-tree-{name}.js"
        # A distinct TAP ID prevents nyc from expunging the prior invocation.
        # The same directory preserves __dirname, fixtures and relative imports.
        with (workspace / twin).open("xb") as copy:
            copy.write((workspace / original).read_bytes())
        verified[twin] = before[original]
        twins.append(twin)
        snapshot = f"tap-snapshots/{original}.test.cjs"
        if (snapshot in before) != (name != "query-selector-all"):
            raise AssertionError(("unexpected consumer snapshot inventory", original))
        snapshots[str(workspace / twin)] = [str(workspace / original),
                                             str(workspace / snapshot) if snapshot in before else None]
        for item in imports:
            request = f"../lib/{item}.js"
            adapter = str(module / (item + ".js"))
            if entries[request] != adapter:
                raise AssertionError(("consumer route", request, adapter))
            expected.append({"test": twin, "request": request, "adapter": adapter})

    route = {"workspace": str(workspace), "entries": entries, "tests": twins, "mocks": {},
             "arborist": [], "directMocks": {}, "snapshots": snapshots, "snapshotLog": str(reads),
             "consumerPids": str(pids), "evidence": str(evidence)}
    runner = ROOT / "scripts/js/api-tap.cjs"
    isolated = dict(env, NODE_OPTIONS=f'--require "{runner}"', VNPM_API_TAP=json.dumps(route))
    args = [node, ".", "test", "--ignore-scripts", "--workspace", "workspaces/arborist",
            "--", "--jobs=6", "--nyc-arg=--no-clean", *twins]
    result = subprocess.run(args, cwd=target, env=isolated, timeout=1500, stdout=subprocess.PIPE)
    sys.stdout.buffer.write(result.stdout)
    sys.stdout.buffer.flush()
    result.check_returncode()
    validate_links(target)
    if sources(workspace) != verified:
        raise AssertionError("changed Arborist sources after vnpm tree loads")
    for path, checksum in tracked.items():
        if hashlib.sha256(path.read_bytes()).digest() != checksum:
            raise AssertionError(f"changed tree consumer adapter {path}")
    seen = [json.loads(line) for line in evidence.read_text().splitlines()]
    if sorted(seen, key=lambda c: c["test"]) != sorted(expected, key=lambda c: c["test"]):
        raise AssertionError(("tree consumer imports", seen, expected))
    loaded = [json.loads(line) for line in reads.read_text().splitlines()]
    if sorted(loaded) != sorted(pair for pair in snapshots.values() if pair[1]):
        raise AssertionError(("tree consumer snapshots", loaded, snapshots))
    lines = result.stdout.splitlines()
    plans = [int(line[3:]) for line in lines if re.fullmatch(rb"1\.\.[0-9]+", line)]
    passed = [line.split(b" - ", 1)[1].split(b" #")[0].decode() for line in lines
              if re.match(rb"^ok [0-9]+ - ", line)]
    if sorted(passed) != sorted(twins) or plans != [len(twins)] or b"SKIP no tests found" in result.stdout:
        raise AssertionError(("tree consumer tests", passed, plans, twins))
    if not any(re.match(rb"^All files(?:\s*\|\s*100){4}\s*\|", line) for line in lines):
        raise AssertionError("incomplete cumulative tree consumer coverage")
    after = raw_coverage(workspace)
    if not previous.items() <= after.items():
        raise AssertionError("tree consumer run replaced an earlier coverage record")
    processes = [json.loads(line) for line in pids.read_text().splitlines()]
    owners = dict(processes)
    if sorted(owners.values()) != sorted(twins) or len(owners) != len(processes):
        raise AssertionError(("unexpected tree consumer processes", processes))
    # Require actual calls from the matching process. Top-level statements
    # reached by importing a loader do not suffice.
    results = {}
    probes = {}
    for file, body in [("load-virtual", "return treeCheck(this.virtualTree)"),
                       ("load-actual", "return this.#pending")]:
        path = module / "arborist" / (file + ".js")
        lines = [i for i, text in enumerate(path.read_text().splitlines(), 1) if text.strip() == body]
        if len(lines) != 1:
            raise AssertionError(("missing loader statement", path, lines))
        probes[file] = (str(path), lines[0])
    hits = set()
    reports = workspace / ".nyc_output"
    for name in after.keys() - previous.keys():
        metadata = json.loads((reports / "processinfo" / name).read_bytes())
        twin = owners.get(metadata["pid"])
        records = json.loads((reports / name).read_bytes())
        if twin:
            key = "load-virtual" if twin == "test/vnpm-tree-diff.js" else "load-actual"
            path, line = probes[key]
            coverage = records[path]
            count = sum(coverage["s"][k] for k, point in coverage["statementMap"].items()
                        if point["start"]["line"] == line)
            if twin in results or not count:
                raise AssertionError(("unexercised or repeated tree loader", twin, key, count))
            results[twin] = count
        for file, entry in records.items():
            if any(entry["s"].values()):
                hits.add(Path(file))
    if sorted(results) != sorted(twins):
        raise AssertionError(("incomplete tree loader execution", results))
    counts = {"diff": 2, "query-selector-all": 2, "yarn-lock": 2, "shrinkwrap": 35}
    if results != {f"test/vnpm-tree-{key}.js": n for key, n in counts.items()}:
        raise AssertionError(("unexpected tree loader counts", results))
    print(f"Arborist tree loader statements: {dict(sorted(results.items()))}.")
    required = {Path(call["adapter"]) for call in expected}
    required.update(module / "arborist" / file for file in ("load-actual.js", "load-virtual.js"))
    if required - hits:
        raise AssertionError(("missing tree consumer hits", required - hits))
    print(f"Arborist vnpm tree consumers: {len(twins)} repeated files, {len(seen)} imports, "
          f"{len(loaded)} original snapshots and {len(required)} required module hits.", flush=True)
