"""Run the pinned workspace's TAP suite via its vnpm development entry."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile

from api_runtime import EXPECTED, digest, install
from reference import BIN, ROOT, export_reference
from upstream import full_reference, workspace_test


MEMBERSHIP = ("libnpmorg", "libnpmteam")
REGISTRY = (*MEMBERSHIP, "libnpmaccess", "libnpmsearch")
SUITES = {name: {"test/index.js": "../lib/index.js"} for name in ("libnpmfund", *REGISTRY)}


def sources(directory):
    return {str(path.relative_to(directory)): hashlib.sha256(path.read_bytes()).hexdigest()
            for tree in ("test", "tap-snapshots")
            for path in sorted((directory / tree).rglob("*")) if path.is_file()}


def missing_branches(workspace):
    hits = set()
    branches = set()
    for raw in (workspace / ".nyc_output").glob("*.json"):
        for path, info in json.loads(raw.read_bytes()).items():
            for key, counts in info["b"].items():
                location = info["branchMap"][key]["loc"]["start"]
                for i, count in enumerate(counts):
                    branch = (Path(path).name, location["line"], location["column"], i)
                    branches.add(branch)
                    if count:
                        hits.add(branch)
    print("Missing branches", sorted(branches - hits), flush=True)


def run(target, node, env, name):
    workspace = target / "workspaces" / name
    before = sources(workspace)
    entry = json.loads((workspace / "package.json").read_bytes())["main"]
    evidence = target.parent / f"{name}-entry.jsonl"
    # Keep the adapter inside the temporary workspace, where tap's nyc
    # instrumenter can measure it. Never replace the reference source.
    staging = workspace / "vnpm-adapter"
    shared = ROOT / "workspaces"
    files = [*shared.glob("*.cjs"), *((shared / name).rglob("*.js")),
             shared / name / "package.json", BIN / "vnpm-api"]
    tracked = {}
    for src in files:
        dest = staging / src.relative_to(ROOT)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dest)
        tracked[dest] = hashlib.sha256(src.read_bytes()).digest()
    if name in REGISTRY:
        runtime = BIN.parent / "lib/vnpm-registry"
        dest = staging / runtime.relative_to(ROOT)
        if digest(runtime) != EXPECTED:
            raise AssertionError("unexpected registry runtime")
        shutil.copytree(runtime, dest)
        if digest(dest) != EXPECTED:
            raise AssertionError("registry runtime did not copy intact")
    adapter = staging / "workspaces" / name / entry
    route = {"workspace": str(workspace), "entry": entry, "adapter": str(adapter),
             "evidence": str(evidence)}
    runner = ROOT / "scripts/js/api-tap.cjs"
    passed = dict(env, NODE_OPTIONS=f'--require "{runner}"', VNPM_API_TAP=json.dumps(route))
    print(f"Routing {name} tests to {adapter}", flush=True)
    added = []
    shared_tests = ("registry", "stream") if name in REGISTRY else ()
    if name in MEMBERSHIP:
        shared_tests += ("membership",)
    for suite in ("bridge", *shared_tests, name):
        source = ROOT / "scripts/js" / f"tap-{suite}.cjs"
        dest = workspace / "test" / f"vnpm-{suite}.js"
        if dest.exists():
            raise AssertionError(f"would replace upstream test {dest}")
        shutil.copyfile(source, dest)
        test = str(dest.relative_to(workspace))
        before[test] = hashlib.sha256(source.read_bytes()).hexdigest()
        added.append(test)
    try:
        workspace_test(target, node, passed, name, coverage_entry=Path(entry).name, added=added)
    except subprocess.CalledProcessError:
        missing_branches(workspace)
        raise
    for file, expected_digest in tracked.items():
        if hashlib.sha256(file.read_bytes()).digest() != expected_digest:
            raise AssertionError(f"adapter differs: {file}")
    if before != sources(workspace):
        raise AssertionError(f"changed upstream {name} tests, fixtures or snapshots")
    calls = [json.loads(line) for line in evidence.read_text().splitlines()]
    expected = [{"test": path, "request": request, "adapter": str(adapter)}
                for path, request in SUITES[name].items()]
    if sorted(calls, key=lambda call: call["test"]) != expected:
        raise AssertionError((calls, expected))
    print(f"Verified {len(calls)} vnpm imports and {len(before)} source digests: {before}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("names", nargs="+", choices=SUITES)
    args = parser.parse_args()
    if [name for _, name in socket.if_nameindex()] != ["lo"]:
        os.execv("/bin/bash", ["bash", str(ROOT / "scripts/loopback.sh"), sys.executable,
                                str(Path(__file__).resolve()), *sys.argv[1:]])
    with tempfile.TemporaryDirectory(prefix="vnpm-api-tap-") as temp:
        if any(name in REGISTRY for name in args.names):
            source = Path(temp) / "runtime-source"
            export_reference(source)
            install(source, BIN.parent)
        target, node, env = full_reference(Path(temp))
        for name in args.names:
            run(target, node, env, name)
