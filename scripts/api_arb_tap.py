"""Cumulative Arborist submodule tests. The independent 60-file upstream
workspace suite remains in upstream.py with its original plan check."""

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
import arb_runtime
from reference import BIN, ROOT, export_reference
from sigstore_runtime import digest
from upstream import full_reference, validate_links


# Test file -> imports made directly by this test, including repeated loads.
IMPORTS = {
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
    "retire-path": ["retire-path"],
    "version-from-tgz": ["version-from-tgz"],
}
MIRROR = {"debug", "inventory"}
ADDED = ["bridge", "arb-extensions", "arb-loader", "arb-paths", "arb-inventory", "arb-client", "arb-spec", "arb-lock-spec", "arb-resolution", "arb-age", "arb-validity", "arb-identity"]


def run(target, node, env):
    workspace = target / "workspaces/arborist"
    before = sources(workspace)
    evidence = target.parent / "arborist-entry.jsonl"
    staging = workspace / "vnpm-adapter"
    shared = ROOT / "workspaces"
    module = staging / "workspaces/arborist/lib"
    export = target.parent / 'source'
    export_reference(export)
    provider = arb_runtime.install(export, staging / '.lake/build')
    tracked = {}
    for source in [*shared.glob("*.cjs"), *((shared / "arborist").rglob("*.js")),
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
    for name in sorted(MIRROR):
        source = f"test/{name}.js"
        dest = module.parent / source
        dest.parent.mkdir(parents=True, exist_ok=True)
        with dest.open("xb") as handle:
            handle.write((workspace / source).read_bytes())
        tracked[dest] = bytes.fromhex(before[source])
        mirror.append(str(dest.relative_to(workspace)))
        original[mirror[-1]] = original.pop(source)
    entries = {f"../lib/{name}.js": str(module / (name + ".js"))
               for requests in original.values() for name in requests}
    expected = [{"test": file, "request": f"../lib/{name}.js", "adapter": str(module / (name + ".js"))}
                for file, requests in original.items() for name in requests]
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
    route = {"workspace": str(workspace), "entries": entries, "evidence": str(evidence),
             "tests": list(original), "mocks": {}, "arborist": mirror}
    runner = ROOT / "scripts/js/api-tap.cjs"
    passed = dict(env, NODE_OPTIONS=f'--require "{runner}"', VNPM_API_TAP=json.dumps(route))
    args = [node, ".", "test", "--ignore-scripts", "--workspace", "workspaces/arborist",
            "--", "--jobs=6", *files]
    result = subprocess.run(args, cwd=target, env=passed, timeout=1500, stdout=subprocess.PIPE)
    sys.stdout.buffer.write(result.stdout)
    sys.stdout.buffer.flush()
    validate_links(target)
    if digest(provider) != arb_runtime.EXPECTED:
        raise AssertionError('changed hosted Git support files')
    if before != sources(workspace):
        raise AssertionError("changed Arborist tests, fixtures or snapshots")
    for path, checksum in tracked.items():
        if hashlib.sha256(path.read_bytes()).digest() != checksum:
            raise AssertionError(f"changed adapter {path}")
    calls = [json.loads(line) for line in evidence.read_text().splitlines()]
    if sorted(calls, key=lambda c: c["test"]) != sorted(expected, key=lambda c: c["test"]):
        raise AssertionError((calls, expected))
    lines = result.stdout.splitlines()
    plans = [int(line[3:]) for line in lines if re.fullmatch(rb"1\.\.[0-9]+", line)]
    paths = [line.split(b" - ", 1)[1].split(b" #")[0].decode() for line in lines
             if re.match(rb"^ok [0-9]+ - (?:test/|vnpm-adapter/workspaces/arborist/test/)", line)]
    if result.returncode or not any(re.match(rb"^All files(?:\s*\|\s*100){4}\s*\|", line) for line in lines):
        missing_branches(workspace)
        result.check_returncode()
        raise AssertionError("incomplete Arborist adapter coverage")
    if sorted(paths) != sorted(files) or plans != [len(files)] or b"SKIP no tests found" in result.stdout:
        raise AssertionError((paths, plans, files))
    for file in {Path(path).name for path in entries.values()}:
        if not any(re.match(rb"^\s*" + re.escape(file.encode()) + rb"(?:\s*\|\s*100){4}\s*\|", line)
                   for line in lines):
            raise AssertionError(f"missing full JS coverage for {file}")
    print(f"Arborist adapter: {len(original)} upstream files, {len(ADDED)} supplementary, "
          f"{len(calls)} imports and {len(before)} source digests checked.", flush=True)


if __name__ == "__main__":
    if [name for _, name in socket.if_nameindex()] != ["lo"]:
        os.execv("/bin/bash", ["bash", str(ROOT / "scripts/loopback.sh"), sys.executable,
                                str(Path(__file__).resolve())])
    with tempfile.TemporaryDirectory(prefix="vnpm-api-arborist-") as temp:
        run(*full_reference(Path(temp)))
