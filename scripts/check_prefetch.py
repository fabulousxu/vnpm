"""Manifest prefetch in build-ideal-tree.js #buildDepStep and promise-call-limit."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json
import os
from pathlib import Path
import shutil
import tempfile

from check_archive import package_bytes
from check_cli import Case, fixture, worker_count
from check_ideal import package
from check_trace import execute
from mock_registry import Registry, Reply, compare_results
from reference import BIN, isolated_env, reference_command


def graph(targets, split=False, absent=False, optional=False):
    root = {"name": "root", "version": "1.0.0", "dependencies": {}}
    docs = {}
    for i, target in enumerate(targets):
        name = f"a-{i:03d}"
        root["dependencies"][name] = "1"
        spec = "^1" if split and i % 2 else "1"
        key = "optionalDependencies" if optional else "dependencies"
        docs[name] = package(name, {"1.0.0": {key: {target: spec}}})
        if not target.startswith("a-") and not absent:
            docs[target] = package(target, {"1.0.0": {}})
    return root, docs


def check_prefetch(npm, binary):
    base = BIN.parent / "solve-raw"
    base.mkdir(exist_ok=True, parents=True)
    raw = Path(tempfile.mkdtemp(prefix="prefetch-", dir=base))
    available = sorted(os.sched_getaffinity(0))
    specs = [
        ("xxxxxxx", {}), ("xxxxxxx", {"split": True}), ("xxyyxxxyyzzzzz", {}),
        ("xyzwxxyyzzwwxyzw", {}), (["x", "a-000", "x", "x", "y", "y", "x"], {}),
        ("xxxxxxx", {"absent": True}), ("xxxxxxx", {"absent": True, "optional": True}),
    ]

    def check(item):
        i, desired = item
        targets, opts = specs[i]
        project, docs = graph(targets, **opts)
        args = ["i", "--no-fund", "--no-audit", "--ignore-scripts", "--json", "--package-lock-only"]
        case = Case(args, files={"project/package.json": json.dumps(project)}, env={"UV_THREADPOOL_SIZE": "1"})
        cpus = available[:desired]
        log = raw / f"{i}-{desired}"
        log.mkdir()
        prefix = ["taskset", "--cpu-list", ",".join(map(str, cpus))]
        (log / "cpus").write_text(repr(cpus))

        def route(base, method, path, headers, body):
            name = path[1:]
            if method != "GET" or body or path.endswith(".tgz"):
                raise AssertionError((log, method, path, body))
            if name == "x" and opts.get("absent"):
                return Reply({"error": "fixture not found"}, 404)
            doc = docs[name]
            info = dict(doc["versions"]["1.0.0"])
            content = package_bytes(info)
            info["dist"] = {"tarball": base + name + "/1.0.0.tgz", "shasum": hashlib.sha1(content).hexdigest()}
            return Reply({**doc, "versions": {"1.0.0": info}, "time": {"1.0.0": "2020-02-01T00:00:00.000Z"}})

        results = []
        with Registry(route, accept_order=True) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            # Let every initially scheduled connection join the accept
            # queue. A full default listen backlog can reorder retries.
            server.server.socket.listen(max(64, len(targets)))
            root = Path(tmp) / "fixture"
            for label, cmd in (("npm", reference_command(npm, args)), ("vnpm", [binary])):
                root.mkdir()
                cwd, env = fixture(case, root, isolated_env)
                env.update(server.env())
                dest = log / label
                server.requests.clear()
                reply = execute(prefix + cmd, args, cwd, env, dest, ports=(server.server.server_port,))
                (dest / "requests").write_text(repr(server.requests))
                results.append((*reply[:4], list(server.requests)))
                shutil.rmtree(root)
        a, b = results
        compare_results(str(log), a, b)
        code, out, _, files, requests = a
        failed = opts.get("absent") and not opts.get("optional")
        if code != int(bool(failed)) or (failed and json.loads(out)["error"]["code"] != "E404"):
            raise AssertionError((log, a[:3]))
        if ("project/package-lock.json" in files) == bool(failed):
            raise AssertionError((log, files.keys()))
        names = [r[1][1:] for r in requests]
        if names[:len(targets)] != list(project["dependencies"]):
            raise AssertionError((log, names))
        if i < 2 and names.count("x") != min(len(targets), max(1, len(cpus) - 1)):
            raise AssertionError((log, names))
        if opts.get("absent") and names.count("x") <= len(targets):
            raise AssertionError((log, "failed reads must be retried", names))
        return len(names)

    with ThreadPoolExecutor(max_workers=min(4, worker_count())) as pool:
        counts = list(pool.map(check, product(range(len(specs)), [1, 2, 3, 4, 6, 16])))
    print(f"Manifest prefetch: {len(counts)} CLI pairs, {sum(counts)} ordered requests. Raw output in {raw}.")
