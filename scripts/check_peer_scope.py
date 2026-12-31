"""Exercise virtual roots in build-ideal-tree.js, edge.js and node.explain."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shutil
import tempfile

from check_archive import package_bytes
from check_cli import Case, fixture, snapshot, worker_count
from check_data import json_equal
from check_ideal import collect, example
from check_install_registry import integrity
from check_peer_errors import normalize
from check_trace import execute
from mock_registry import Registry, Reply, compare_results
from reference import BIN, isolated_env, reference_command


def scope_cases():
    # In the virtual group built for layer, the sourceReference belongs
    # to the requesting project. The plugin belongs to layer's virtual tree.
    for root, parent, peer, optional, mode, target in product(
            ["1", "2", "*"], ["1", "2", "*"], ["^1", "^2"], [False, True],
            [{}, {"strictPeerDeps": True}, {"legacyPeerDeps": True}, {"force": True}],
            ["$host", "1", "$other"]):
        plugin = {"peerDependencies": {"host": peer}}
        if optional:
            plugin["peerDependenciesMeta"] = {"host": {"optional": True}}
        deps = {"layer": "1", "host": root}
        nested = {"addon": "1", "host": parent}
        versions = {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}}
        if target == "$other":
            deps["other"] = root
            nested["other"] = parent
        yield example(deps, {
            "layer": {"1.0.0": {"dependencies": nested}},
            "addon": {"1.0.0": plugin},
            "host": versions, "other": versions,
        }, extra={"overrides": {"layer": {"host": target}}}, options=mode)


def registry():
    packages = {
        "host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}},
        "addon": {"2.0.0": {"peerDependencies": {"host": "^2.0.0"}}},
        "layer": {"1.1.0": {"dependencies": {"host": "2", "addon": "2"}}},
        "wrapper": {"1.0.0": {"dependencies": {"layer": "1"}}},
    }
    return catalog_route(packages)


def catalog_route(packages):
    docs, blobs = {}, {}
    for name, versions in packages.items():
        rows = {}
        docs[name] = {"name": name, "dist-tags": {"latest": max(versions)}, "versions": rows}
        for version, extra in versions.items():
            manifest = {"name": name, "version": version, **extra}
            path = f"{name}/-/{name}-{version}.tgz"
            blob = package_bytes(manifest)
            blobs[path] = blob
            rows[version] = {**manifest, "dist": {"tarball": "{URL}" + path, "integrity": integrity(blob)}}

    def route(base, method, path, headers, body):
        name = path.lstrip("/")
        if method != "GET" or body:
            raise AssertionError((method, path))
        if name in docs:
            return Reply(json.loads(json.dumps(docs[name]).replace("{URL}", base)), content_length=True)
        if name in blobs:
            return Reply(blobs[name])
        raise AssertionError(path)

    return route


def check_peer_scope(npm, env, binary):
    inputs = list(scope_cases())
    if len(inputs) != 432:
        raise AssertionError(len(inputs))
    for d, expected, got in collect(npm, env, BIN / "dataProbe", inputs):
        if not json_equal(expected, got):
            raise AssertionError((d, expected, got))

    parent = BIN.parent / "differential"
    parent.mkdir(parents=True, exist_ok=True)
    raw = Path(tempfile.mkdtemp(prefix="peer-scope-", dir=parent))

    def check(item):
        i, (nested, wrapped, flags) = item
        log = raw / str(i)
        log.mkdir()
        rules = {"host": "$host"}
        project = {"name": "app", "version": "1.0.0",
                   "dependencies": {"wrapper" if wrapped else "layer": "1", "host": "1"},
                   "overrides": {"layer": rules} if nested else rules}
        args = ["install", "--no-audit", "--no-fund", "--no-progress", "--ignore-scripts",
                "--maxsockets=1", "--json", *flags]
        strict = "--strict-peer-deps" in args
        case = Case(args, files={"project/package.json": json.dumps(project)}, dirs=("cache/_logs",),
                    env={"UV_THREADPOOL_SIZE": "1"})
        results = []
        with Registry(registry()) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            for label, cmd in (("npm", reference_command(npm, args)), ("vnpm", [binary])):
                root.mkdir()
                cwd, settings = fixture(case, root, isolated_env)
                settings.update(server.env())
                target = log / label
                before = snapshot(cwd)
                server.requests.clear()
                result = execute(cmd, args, cwd, settings, target, ports=(server.server.server_port,))
                (target / "requests").write_text(repr(server.requests))
                if strict and snapshot(cwd) != before:
                    raise AssertionError((target, "strict peer failure wrote to project"))
                values, _, _ = normalize(target, root, "present" if strict else "absent", result)
                results.append((*values, list(server.requests)))
                shutil.rmtree(root)
        a, b = results
        compare_results(str(log), a, b)
        code, out, _, files, requests = b
        if strict:
            if code != 1 or json.loads(out)["error"]["code"] != "ERESOLVE":
                raise AssertionError((log, code, out))
            report = files["cache/_logs/<RUN>-eresolve-report.txt"][2].decode()
            for text in ['overridden host@"1" (was "2") from layer@1.1.0',
                         'peer overridden host@"2" (was "^2.0.0") from addon@2.0.0',
                         'layer@"1" from ' + ("wrapper@1.0.0" if wrapped else "the root project")]:
                if text not in report:
                    raise AssertionError((log, text, report))
            if any(path.endswith(".tgz") for _, path, _, _ in requests):
                raise AssertionError((log, requests))
        else:
            pkg = json.loads(files["project/node_modules/host/package.json"][2])
            if code != 0 or pkg["version"] != "1.2.0":
                raise AssertionError((log, code, pkg))

    modes = [[], ["--force"], ["--legacy-peer-deps"], ["--strict-peer-deps"],
             ["--strict-peer-deps", "--package-lock-only"], ["--strict-peer-deps", "--color=always"]]
    scenarios = list(product([False, True], [False, True], modes))
    with ThreadPoolExecutor(worker_count()) as pool:
        list(pool.map(check, enumerate(scenarios)))
    print(f"Peer references: {len(inputs)} trees, {len(scenarios)} CLI comparisons including full reports. Raw: {raw}")
