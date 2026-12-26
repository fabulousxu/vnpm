"""Per-placement HTTP cache behavior for aliases sharing one registry tarball.

Exercises the repeated paths in smoke-tests/test/large-install.js using
inert packages and a registry that offers a fresh, stale or no cache entry.
"""

from itertools import product
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_archive import package_bytes
from check_cli import fixture, snapshot
from check_fetch import normalize_cache
from check_install_registry import integrity
from check_ls import files
from check_registry_cli import pair
from check_reify import install
from mock_registry import Registry, Reply, compare_results
from reference import BIN
from test_ports import guard


PATH = "/shared/-/shared-1.0.0.tgz"


def repeated_registry_case(command, count, with_integrity, control):
    names = [f"alias-{i}" for i in range(count)]
    root = {"name": "project", "version": "1.0.0", "dependencies": {name: "npm:shared@1.0.0" for name in names}}
    pkg = {"name": "shared", "version": "1.0.0"}
    data = package_bytes(pkg)
    source = pkg | {"resolved": "https://registry.npmjs.org" + PATH}
    if with_integrity:
        source["integrity"] = integrity(data)
    lock = {"": root, **{"node_modules/" + name: source for name in names}}
    project = files({"": root})
    project["project/package-lock.json"] = json.dumps({
        **root, "lockfileVersion": 3, "requires": True, "packages": lock})

    def respond(base, method, route, headers, body):
        if method != "GET" or route != PATH or body:
            raise AssertionError((method, route, body))
        return Reply(data, headers={"cache-control": control, "content-type": "application/octet-stream"})

    return install(command + " --no-fund --maxsockets=1", project), respond


def inspect(label, result, count, requests, entries):
    code, _, stderr, tree, traffic = result
    if code or stderr or [p for _, p, _, _ in traffic] != [PATH] * requests:
        raise AssertionError((label, code, stderr, traffic))
    for i in range(count):
        doc = tree[f"project/node_modules/alias-{i}/package.json"][2]
        if json.loads(doc) != {"name": "shared", "version": "1.0.0"}:
            raise AssertionError((label, i, doc))
    rows = [row for path, contents in tree.items()
            if "/index-v5/" in path and contents[0] == "file" for row in contents[2].splitlines() if row]
    if len(rows) != entries:
        raise AssertionError((label, entries, rows))


def cache_reuse(npm, binary, isolated_env, with_integrity):
    count = 4
    case, route = repeated_registry_case("ci", count, with_integrity, "public, max-age=300")
    programs = [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]), ("vnpm", [binary])]
    with Registry(route) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        expected = []
        for side, entry in programs:
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            known = set()
            for i, flags in enumerate([[], ["--offline"], ["--prefer-offline"]]):
                label = f"repeat-{with_integrity}-{i}"
                server.requests.clear()
                cmd = guard([server.server.server_port], [*entry, *case.args.split(), *flags])
                start = time.time_ns() // 1_000_000
                proc = subprocess.run(cmd, cwd=cwd, env=env | server.env(), stdin=subprocess.DEVNULL,
                                      capture_output=True, timeout=40)
                end = time.time_ns() // 1_000_000
                log = BIN.parent / "install_registry-raw" / (label + "-" + side)
                tree = normalize_cache(snapshot(root), log, start, end, known=known, pacote=True)
                result = (proc.returncode, proc.stdout, proc.stderr, tree, list(server.requests))
                if side == "npm":
                    expected.append(result)
                else:
                    compare_results(label, expected[i], result)
                inspect(label, result, count, count if not i else 0, count if with_integrity or not i else 1)
            shutil.rmtree(root)


def repeated_metadata_case(count, same_spec, control):
    names = ["parent-" + str(i) for i in range(count)]
    root = {"name": "project", "version": "1.0.0", "dependencies": {name: "1.0.0" for name in names}}
    specs = ["1.0.0", "^1.0.0", "*", "~1.0.0"]
    docs = {"shared": {"name": "shared", "version": "1.0.0"}}
    for i, name in enumerate(names):
        deps = {"shared": specs[0 if same_spec else i]}
        docs[name] = {"name": name, "version": "1.0.0", "dependencies": deps}
    archives = {f"/{name}/-/{name}-1.0.0.tgz": package_bytes(doc) for name, doc in docs.items()}

    def respond(base, method, route, headers, body):
        if method != "GET" or body:
            raise AssertionError((method, route, body))
        if route in archives:
            return Reply(archives[route])
        name = route[1:]
        path = f"/{name}/-/{name}-1.0.0.tgz"
        dist = {"tarball": base + path[1:], "integrity": integrity(archives[path])}
        info = docs[name] | {"dist": dist}
        doc = {"name": name, "versions": {"1.0.0": info}, "dist-tags": {"latest": "1.0.0"}}
        return Reply(doc, headers={"cache-control": control, "content-type": "application/json"})

    return install("install --no-fund --maxsockets=1", files({"": root})), respond


def check_metadata(npm, binary, isolated_env):
    def compare(count, same_spec, control, cores):
        label = f"shared-{count}-{same_spec}-{control}-{cores}"
        case = repeated_metadata_case(count, same_spec, control)
        a, b = pair("install_registry", (label, case), npm, binary, isolated_env)
        compare_results(label, a, b)
        status, _, stderr, tree, requests = b
        reads = sum(path == "/shared" for _, path, _, _ in requests)
        if status or stderr or reads != min(count, max(1, cores - 1)):
            raise AssertionError((label, status, stderr, reads))
        manifest = tree["project/node_modules/shared/package.json"][2]
        if json.loads(manifest) != {"name": "shared", "version": "1.0.0"}:
            raise AssertionError((label, manifest))

    def parallelism():
        out = subprocess.check_output(["node", "-p", "require('node:os').availableParallelism()"],
                                      cwd=npm.parent, env={"PATH": os.environ["PATH"]}, timeout=10)
        return int(out)

    cores = parallelism()
    for count, same, control in product(
            (2, 4), (True, False), ("no-store", "public, max-age=0", "public, max-age=300")):
        compare(count, same, control, cores)

    # Pin only this test thread and its new children. Restore even on failure.
    before = os.sched_getaffinity(0)
    limits = []
    try:
        for n in range(1, min(5, len(before)) + 1):
            os.sched_setaffinity(0, sorted(before)[:n])
            available = parallelism()
            limits.append(available)
            compare(4, False, "public, max-age=300", available)
    finally:
        os.sched_setaffinity(0, before)
    print(f"Shared metadata: 12 cache and spec cases match, plus availableParallelism {limits}.")


def check_registry_duplicates(npm, binary, isolated_env):
    for command, count, claim, control in product(
            ("ci", "install"), (1, 2, 4), (False, True), ("no-store", "public, max-age=300", "public, max-age=0")):
        case = repeated_registry_case(command, count, claim, control)
        label = f"repeated-{command}-{count}-{claim}-{control}"
        a, b = pair("install_registry", (label, case), npm, binary, isolated_env)
        compare_results(label, a, b)
        inspect(label, b, count, count, 0 if control == "no-store" else count)
    for claim in (False, True):
        cache_reuse(npm, binary, isolated_env, claim)
    print("Repeated archives: 36 cold installs and six ci cache reuse steps match.")
    check_metadata(npm, binary, isolated_env)
