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

import child_runtime
import config_runtime
import exec_runtime
import sigstore_runtime
from check_api_pack import attest_material
from check_workspace_routes import library_routes, record_routes
from api_runtime import EXPECTED, digest, install
from reference import BIN, ROOT, check_temp_root, export_reference
from upstream import full_reference, workspace_test


MEMBERSHIP = ("libnpmorg", "libnpmteam")
ARCHIVE = ("libnpmpack", "libnpmdiff", "libnpmexec")
REGISTRY = (*MEMBERSHIP, "libnpmaccess", "libnpmsearch", "libnpmpublish", *ARCHIVE)
SUITES = {name: [("test/index.js", "../lib/index.js")] for name in ("libnpmfund", *REGISTRY)}
VERSION = ("commit", "enforce-clean", "index", "read-json", "retrieve-tag", "tag", "version", "version", "write-json")
SUITES["libnpmversion"] = [(f"test/{file}.js", f"../lib/{file}.js") for file in VERSION]
DIFF = ("format-diff", "index", "should-print-patch", "tarball", "untar")
SUITES["libnpmdiff"] = [(f"test/{file}.js", f"../lib/{file}.js") for file in DIFF]
PUBLISH = ("test/publish.js", "..")
SUITES["libnpmpublish"] = ([PUBLISH] * 16 + [("test/publish.js", "../lib/provenance")] +
                           [PUBLISH] * 12 + [("test/unpublish.js", "..")])
EXEC = {"file-exists": 1, "get-bin-from-manifest": 1, "index": 1, "local": 19, "prompt": 12,
        "registry": 35, "run-script": 27, "strict-allow-scripts-preflight": 1, "with-lock": 1}
SUITES["libnpmexec"] = [
    (f"test/{file}.js", f"../lib/{'index' if file in ('local', 'prompt', 'registry') else file}.js")
    for file, count in EXEC.items() for _ in range(count)]
# Counts and call order are measured from a separate run of the original
# test files with Module.prototype.load observation only. Cached imports
# do not trigger new loads. t.mock creates isolated modules each time.
CONFIG = {
    "definitions/definition": ["definitions/definition"],
    "definitions/definitions": ["definitions/definitions"] * 173,
    "definitions/index": ["definitions/index"],
    "env-replace": ["env-replace"],
    "extension-file": ["index", "definitions/index"],
    "index": ["definitions/definition", "definitions/index", "index", "index"],
    "nerf-dart": ["nerf-dart"],
    "parse-field": ["parse-field", "definitions/definitions"],
    "set-envs": ["set-envs"] + ["definitions/index"] * 6,
    "type-defs": ["type-defs"],
    "type-description": ["type-description", "definitions/definitions"],
}
SUITES["config"] = [(f"test/{file}.js", f"lib/{module}.js")
                    for file, modules in CONFIG.items() for module in modules]
CHILD = ("libnpmversion", *ARCHIVE)
MOCKS = {"@npmcli/git": "git.cjs", "@npmcli/run-script": "run-script.cjs", "proc-log": "log.cjs"}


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


def run(target, node, env, name, reference):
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
    if name == "config":
        files.append(shared / name / "catalog.json")
    if name in ARCHIVE:
        files.append(BIN / "vnpm")
    if name in ("libnpmdiff", "libnpmexec"):
        files.extend([*(shared / "libnpmpack").rglob("*.js"), shared / "libnpmpack/package.json"])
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
    if name in (*CHILD, "config"):
        runtime = BIN.parent / "lib/vnpm-child"
        dest = staging / runtime.relative_to(ROOT)
        if digest(runtime) != child_runtime.EXPECTED:
            raise AssertionError("unexpected process runtime")
        shutil.copytree(runtime, dest)
        if digest(dest) != child_runtime.EXPECTED:
            raise AssertionError("process runtime did not copy intact")
    adapter = staging / "workspaces" / name / entry
    entries = {request: str((adapter.parent.parent / "test" / request).resolve())
               for _, request in SUITES[name]}
    mocks = {key: str(staging / "workspaces" / file) for key, file in MOCKS.items()} if name == "libnpmversion" else {}
    route = {"workspace": str(workspace), "entries": entries, "evidence": str(evidence),
             "tests": list(dict(SUITES[name])), "mocks": mocks}
    if name == "config":
        # Give the tests and implementation the same physical copy of
        # node-gyp. The unmodified set-envs suite uses require.resolve.
        package = dest / "node_modules/node-gyp"
        original = reference / "node_modules/node-gyp"
        development = target / "node_modules/node-gyp"
        dev_digest = digest(development)
        # The installed development tree may additionally ship these docs.
        # Verify both complete trees and all common files. Never use that
        # potentially extended tree as the implementation's dependency.
        installed = {p.relative_to(development) for p in development.rglob("*") if p.is_file()}
        pinned = {p.relative_to(original) for p in original.rglob("*") if p.is_file()}
        docs = {Path(p) for p in ("README.md", "CHANGELOG.md", "gyp/docs/README.md")}
        if installed not in (pinned, pinned | docs) or any(
                (development / k).read_bytes() != (original / k).read_bytes() for k in pinned):
            raise AssertionError("unexpected development node-gyp files")
        if digest(package) != digest(original):
            raise AssertionError("different node-gyp dependencies")
        local = workspace / "node_modules/node-gyp"
        if local.parent.is_symlink() or local.exists() or local.is_symlink():
            raise AssertionError(f"unexpected workspace dependency at {local}")
        local.parent.mkdir(exist_ok=True)
        local.symlink_to(os.path.relpath(package, local.parent), target_is_directory=True)
        route["config"] = True
        route["entries"] = entries = {str(path.relative_to(shared / name)): str(staging / path.relative_to(ROOT))
                                      for path in (shared / name / "lib").rglob("*.js")}
        runtime = BIN.parent / "lib/vnpm-config"
        dest = staging / runtime.relative_to(ROOT)
        if digest(runtime) != config_runtime.EXPECTED:
            raise AssertionError("unexpected config runtime")
        shutil.copytree(runtime, dest)
        if digest(dest) != config_runtime.EXPECTED:
            raise AssertionError("config runtime did not copy intact")
    if name == "libnpmexec":
        route["exec"] = True
        runtime = BIN.parent / "lib/vnpm-exec"
        dest = staging / runtime.relative_to(ROOT)
        if digest(runtime) != exec_runtime.EXPECTED:
            raise AssertionError("unexpected exec runtime")
        shutil.copytree(runtime, dest)
        if digest(dest) != exec_runtime.EXPECTED:
            raise AssertionError("exec runtime did not copy intact")
    if name == "libnpmpublish":
        route["publish"] = True
        route["entries"] = entries = {"..": str(adapter), "../lib/provenance": str(adapter.with_name("provenance.js"))}
        route["mocks"] = {"sigstore": str(staging / "workspaces/sigstore.cjs"),
                          "proc-log": str(staging / "workspaces/log.cjs")}
    if name == "libnpmdiff":
        route["tarball"] = str(staging / "workspaces/diff-fetch.cjs")
    if name in ("libnpmdiff", "libnpmexec"):
        archive = "test/fixtures/git-test.tgz"
        sample = target / "workspaces/libnpmpack" / archive
        if (workspace / archive).exists() or sample.is_symlink():
            raise AssertionError(f"unsafe supplementary Git fixture {archive}")
        shutil.copyfile(sample, workspace / archive)
        before[archive] = hashlib.sha256(sample.read_bytes()).hexdigest()
    if name in ARCHIVE:
        fixture = target.parent / f"{name}-tuf.json"
        fixture.write_text(json.dumps(attest_material(reference)))
        route["attest"] = str(fixture)
    if name in (*ARCHIVE, "libnpmpublish"):
        runtime = BIN.parent / "lib/vnpm-sigstore"
        dest = staging / runtime.relative_to(ROOT)
        if sigstore_runtime.digest(runtime) != sigstore_runtime.EXPECTED:
            raise AssertionError("unexpected Sigstore runtime")
        shutil.copytree(runtime, dest)
        if sigstore_runtime.digest(dest) != sigstore_runtime.EXPECTED:
            raise AssertionError("Sigstore runtime did not copy intact")
    adapter_map = None
    if name == "libnpmversion":
        adapter_map = staging / "coverage.cjs"
        shutil.copyfile(ROOT / "scripts/js/api-coverage.cjs", adapter_map)
        for file in (adapter_map, workspace / "map.js"):
            tracked[file] = hashlib.sha256(file.read_bytes()).digest()
        coverage = target.parent / f"{name}-map.jsonl"
        route["coverage"] = str(coverage)
    runner = ROOT / "scripts/js/api-tap.cjs"
    passed = dict(env, NODE_OPTIONS=f'--require "{runner}"', VNPM_API_TAP=json.dumps(route))
    print(f"Routing {name} tests to {adapter}", flush=True)
    added = []
    shared_tests = ("registry", "stream") if name in REGISTRY else ()
    if name in (*CHILD, "config"):
        shared_tests += ("document", "child")
    if name in MEMBERSHIP:
        shared_tests += ("membership",)
    if name in ARCHIVE:
        shared_tests += ("pack-wire", "pack-local", "pack-git", "pack-registry", "pack-trust")
        if name in ("libnpmdiff", "libnpmexec"):
            shared_tests += ("libnpmpack", "git-inspection")
    if name == "libnpmexec":
        shared_tests += ("exec-source", "exec-lease", "shared-channel", "exec-channel", "exec-cache", "arb-client")
    if name == "config":
        shared_tests += ("config-storage", "config-fields", "arb-client", "config-channel")
    if name in (*ARCHIVE, "libnpmpublish", "config"):
        source = ROOT / "scripts/js/tap-inject.cjs"
        fixture = workspace / "test/fixtures/vnpm-inject.cjs"
        if fixture.exists():
            raise AssertionError(f"would replace upstream test fixture {fixture}")
        shutil.copyfile(source, fixture)
        before[str(fixture.relative_to(workspace))] = hashlib.sha256(source.read_bytes()).hexdigest()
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
        report = workspace_test(target, node, passed, name, coverage_entry=Path(entry).name, added=added,
                                adapter_map=adapter_map)
    except (subprocess.CalledProcessError, RuntimeError):
        missing_branches(workspace)
        raise
    if adapter_map:
        mapping = [json.loads(line) for line in coverage.read_text().splitlines()]
        if sorted(row["file"] for row in mapping) != sorted([*dict(SUITES[name]), *added]):
            raise AssertionError(mapping)
        for row in mapping:
            source = row["file"].replace("test/", "lib/", 1)
            expected = {source, f"vnpm-adapter/workspaces/{name}/{source}"}
            if row["targets"] != [source] or not expected.issubset(row["include"]):
                raise AssertionError(row)
    for file, expected_digest in tracked.items():
        if hashlib.sha256(file.read_bytes()).digest() != expected_digest:
            raise AssertionError(f"adapter differs: {file}")
    if name == "config" and (local.resolve(strict=True) != package or digest(package) != digest(original) or
                              digest(development) != dev_digest):
        raise AssertionError("node-gyp identity changed during config tests")
    if before != sources(workspace):
        raise AssertionError(f"changed upstream {name} tests, fixtures or snapshots")
    calls = [json.loads(line) for line in evidence.read_text().splitlines()]
    expected = [{"test": path, "request": request, "adapter": entries[request]}
                for path, request in SUITES[name]]
    if name == "libnpmdiff":
        pos = DIFF.index("tarball")
        expected.insert(pos, {"test": "test/tarball.js", "request": "pacote", "adapter": route["tarball"]})
    if sorted(calls, key=lambda call: call["test"]) != expected:
        raise AssertionError((calls, expected))
    record_routes(workspace, report, calls, library_routes(name, SUITES[name]), added, before)
    print(f"Verified {len(calls)} vnpm imports and {len(before)} source digests: {before}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("names", nargs="+", choices=SUITES)
    args = parser.parse_args()
    if [name for _, name in socket.if_nameindex()] != ["lo"]:
        os.execv("/bin/bash", ["bash", str(ROOT / "scripts/loopback.sh"), sys.executable,
                                str(Path(__file__).resolve()), *sys.argv[1:]])
    with tempfile.TemporaryDirectory(prefix="vnpm-api-tap-", dir=check_temp_root()) as temp:
        source = Path(temp) / "runtime-source"
        if any(name in (*REGISTRY, *CHILD, "config") for name in args.names):
            export_reference(source)
            if any(name in REGISTRY for name in args.names):
                install(source, BIN.parent)
            if "config" in args.names:
                config_runtime.install(source, BIN.parent)
            if any(name in (*CHILD, "config") for name in args.names):
                child_runtime.install(source, BIN.parent)
            if "libnpmexec" in args.names:
                exec_runtime.install(source, BIN.parent)
            if "libnpmpublish" in args.names:
                sigstore_runtime.install(source, BIN.parent)
        target, node, env = full_reference(Path(temp))
        for name in args.names:
            run(target, node, env, name, source)
