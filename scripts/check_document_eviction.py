"""Arborist packument-cache.js as observed by an actual package-lock-only install."""

import json
import subprocess
import tempfile
from pathlib import Path

from check_archive import package_bytes
from check_cli import Case
from check_install_registry import integrity
from check_ls import files
from check_registry_cli import pair
from mock_registry import Reply, compare_results


def heap_options(limit):
    return (f"--max-old-space-size={limit}", "--max-semi-space-size=4")


def eviction_case(size, count, limit):
    # Placing the last parent needs the oldest and a recent package at a
    # different version. no-store makes every in-memory miss observable.
    names = [f"a{i:02}" for i in range(count)] + ["last"]
    root = {"name": "app", "version": "1.0.0", "dependencies": dict.fromkeys(names, "1.0.0")}
    packages = {name: {"name": name} for name in names}
    packages["last"]["dependencies"] = {names[0]: "^2.0.0", names[-2]: "^2.0.0"}

    def serve(url, method, path, headers, body):
        if method != "GET" or body or path[1:] not in packages:
            raise AssertionError((method, path, body))
        name = path[1:]
        versions = {}
        for version in ("1.0.0", "2.0.0"):
            pkg = packages[name] | {"version": version}
            tgz = f"{url}{name}/-/{name}-{version}.tgz"
            dist = {"tarball": tgz, "integrity": integrity(package_bytes(pkg))}
            versions[version] = pkg | {"dist": dist}
        doc = {"name": name, "versions": versions, "dist-tags": {"latest": "2.0.0"}, "pad": ""}
        raw = json.dumps(doc).encode()
        if size < len(raw) or not raw.endswith(b'"}'):
            raise AssertionError((size, len(raw), raw[-20:]))
        return Reply(raw[:-2] + b"x" * (size - len(raw)) + raw[-2:], headers={"cache-control": "no-store"})

    opts = {"UV_THREADPOOL_SIZE": "1", "NODE_OPTIONS": " ".join(heap_options(limit))}
    case = Case("install --no-fund --ignore-scripts --no-audit --maxsockets=1 --package-lock-only --json",
                env=opts, files=files({"": root}))
    return case, serve


def check_document_eviction(npm, binary, isolated_env):
    # Query the same V8 separately. Its young generation size can vary by
    # version. Take the last equal-size body that fits 24 times, then add a byte.
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        heap = int(subprocess.check_output(
            ["node", *heap_options(96), "--print", "require('node:v8').getHeapStatistics().heap_size_limit"],
            cwd=tmp, env=isolated_env(Path(tmp)), timeout=15))
    budget = heap // 4
    boundary = (2 * (budget // 24) + 1) // 3
    if not (10_000 <= boundary < 999_999 and
            24 * (boundary * 3 // 2) <= budget < 24 * ((boundary + 1) * 3 // 2)):
        raise AssertionError(("unexpected test heap", heap, boundary))

    cases = [(4, 96, 950_000, False), (4, 256, 950_000, False),
             (24, 96, 950_000, True), (24, 256, 950_000, False),
             (23, 96, boundary, False), (23, 96, boundary + 1, True)]
    for count, limit, size, evicts in cases:
        label = f"packument-lru-{count}-{limit}-{size}"
        a, b = pair("install_registry", (label, eviction_case(size, count, limit)), npm, binary, isolated_env)
        compare_results(label, a, b)
        code, _, stderr, tree, requests = a
        paths = [p for _, p, _, _ in requests]
        expected = [f"/a{i:02}" for i in range(count)] + ["/last"] + (["/a00"] if evicts else [])
        if code or stderr or paths != expected:
            raise AssertionError((label, code, stderr, paths, expected))
        lock = json.loads(tree["project/package-lock.json"][2])["packages"]
        for name in ("a00", f"a{count - 1:02}"):
            for prefix, version in [("", "1.0.0"), ("node_modules/last/", "2.0.0")]:
                loc = prefix + "node_modules/" + name
                if lock[loc]["version"] != version:
                    raise AssertionError((label, loc, lock[loc]))
    print(f"Document cache: {len(cases)} install pairs, V8 heap {heap}, boundary {boundary} bytes.")
