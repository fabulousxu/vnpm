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
from check_install_cli import checked_time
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


def run_comparison(npm, binary, log, project, args, route, fails):
    case = Case(args, files={"project/package.json": json.dumps(project)}, dirs=("cache/_logs",),
                env={"UV_THREADPOOL_SIZE": "1"})
    results = []
    with Registry(route) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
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
            if fails and snapshot(cwd) != before:
                raise AssertionError((target, "strict peer failure wrote to project"))
            values, start, end = normalize(target, root, "present" if fails else "absent", result)
            code, out, err, tree = values
            if not fails and "--json" not in args:
                out = checked_time(out, end - start, target / "elapsed-stdout")
            results.append((code, out, err, tree, list(server.requests)))
            shutil.rmtree(root)
    a, b = results
    compare_results(str(log), a, b)
    return b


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
        b = run_comparison(npm, binary, log, project, args, registry(), strict)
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
    check_origins(npm, binary, raw)


def report_cases():
    # The shortcut below #findHoistableNode returns a real descendant.
    # A branch brought in by a peer and one brought in by a dev dependency
    # both lack the virtual sourceReference on Node.explain().
    def optional(name, spec):
        return {"peerDependencies": {name: spec}, "peerDependenciesMeta": {name: {"optional": True}}}

    yield "dev", ["--omit=optional"], {
        "dependencies": {"beta": "*"}, "optionalDependencies": {"epsilon": "^1.2.0"},
        "devDependencies": {"alpha": "1"},
    }, {
        "alpha": {"1.2.0": {"optionalDependencies": {"gamma": "1"}}},
        "beta": {"2.0.0": optional("epsilon", "2")},
        "gamma": {"1.2.0": {"peerDependencies": {"epsilon": "^2.0.0"}}},
        "epsilon": {"1.2.0": {}, "2.0.0": {}},
    }
    yield "peer", ["--omit=dev"], {
        "peerDependencies": {"delta": "1.0.0", "alpha": "1"},
        "optionalDependencies": {"epsilon": "1.0.0"},
    }, {
        "alpha": {"1.2.0": {"dependencies": {"epsilon": "^2.0.0"}}},
        "delta": {"1.0.0": optional("epsilon", "2")},
        "epsilon": {"1.0.0": {}, "2.0.0": {}},
    }
    # PlaceDep.explainPeerConflict follows peer.dep.explain(peer.edge)
    # back from a virtual source to the package installed by the project.
    yield "virtual", [], {
        "dependencies": {"beta": "^1.2.0"}, "optionalDependencies": {"gamma": "1.0.0"},
        "devDependencies": {"epsilon": "^1.2.0"},
    }, {
        "beta": {"1.2.0": {"dependencies": {"delta": "^2.0.0"}}},
        "gamma": {"1.0.0": optional("delta", "1.0.0")},
        "delta": {"1.0.0": {"peerDependencies": {"epsilon": "2"}}, "2.0.0": {}},
        "epsilon": {"1.2.0": {}, "2.0.0": {}},
    }
    # Node.explain memoizes the completed explanations at the cycle.
    # Reaching beta again through another incoming edge, or asking for
    # current after the request, must retain the same cut at alias.
    yield "cycle", [], {
        "dependencies": {"epsilon": "1", "alias": "npm:alpha@1"},
        "optionalDependencies": {"beta": "^1.2.0"},
    }, {
        "alpha": {"1.2.0": {"optionalDependencies": {"beta": "^2.0.0", "epsilon": "1"}}},
        "beta": {"1.2.0": optional("epsilon", "2"),
                 "2.0.0": {"optionalDependencies": {"epsilon": "^1.2.0"}, "dependencies": {"alias": "npm:gamma@1"}}},
        "gamma": {"2.0.0": {}}, "epsilon": {"1.2.0": {}, "2.0.0": {}},
    }
    yield "cross", ["--prefer-dedupe"], {
        "dependencies": {"beta": "1.0.0", "alias": "npm:alpha@1"},
        "peerDependencies": {"epsilon": "^2.0.0"},
    }, {
        "alpha": {"1.2.0": {"peerDependencies": {"beta": "*", "epsilon": "1"},
                            "peerDependenciesMeta": {"beta": {"optional": True}, "epsilon": {"optional": True}}}},
        "beta": {"1.0.0": {"peerDependencies": {"gamma": "2"}, "dependencies": {"alias": "npm:delta@1"}}},
        "gamma": {"2.0.0": {"dependencies": {"epsilon": "*"}}},
        "delta": {"2.0.0": {}}, "epsilon": {"1.2.0": {}, "2.0.0": {}},
    }
    # Node._reloadNamedEdges walks the alias subtree before its sibling,
    # although the sibling entered the inventory earlier than that subtree.
    yield "order", [], {
        "dependencies": {"alias": "npm:delta@1"}, "peerDependencies": {"epsilon": "*"},
        "optionalDependencies": {"beta": "^1.2.0"},
    }, {
        "beta": {"1.2.0": {"optionalDependencies": {"zeta": "^1.2.0"}, "dependencies": {"epsilon": "^1.2.0"}}},
        "delta": {"1.2.0": {"dependencies": {"epsilon": "1.0.0"}}},
        "epsilon": {"1.0.0": optional("zeta", "^1.2.0"), "1.2.0": optional("zeta", "1.0.0"), "2.0.0": {}},
        "zeta": {"1.0.0": {}, "1.2.0": {}},
    }
    # In a nested placement, peerConflict is the old node directly.
    # display.js emits only the first log call at the default level.
    yield "nested", ["--install-strategy=nested"], {
        "dependencies": {"alpha": "^1.2.0", "epsilon": "1.0.0"},
    }, {
        "alpha": {"1.2.0": {"dependencies": {"gamma": "1.0.0", "epsilon": "2"}}},
        "gamma": {"1.0.0": {"peerDependencies": {"zeta": "^2.0.0"}}},
        "epsilon": {"1.0.0": {"peerDependencies": {"zeta": "*"}}, "2.0.0": optional("zeta", "^1.2.0")},
        "zeta": {"1.2.0": {}, "2.0.0": {}},
    }
    yield "optional", ["--install-strategy=nested"], {
        "dependencies": {"epsilon": "*"}, "optionalDependencies": {"gamma": "^2.0.0"},
    }, {
        "gamma": {"2.0.0": {"peerDependencies": {"zeta": "1.0.0", "epsilon": "1.0.0"},
                            "peerDependenciesMeta": {"epsilon": {"optional": True}}}},
        "epsilon": {"1.0.0": {}, "2.0.0": {"peerDependencies": {"zeta": "^1.2.0"}}},
        "zeta": {"1.0.0": {}, "1.2.0": {}},
    }


def check_origins(npm, binary, raw):
    def check(item):
        i, ((kind, flags, extra, packages), options) = item
        project = {"name": "app", "version": "1.0.0", **extra}
        args = ["install", "--no-audit", "--no-fund", "--no-progress", "--ignore-scripts",
                "--maxsockets=1", *flags, *options]
        log = raw / f"{kind}-{i}"
        log.mkdir()
        fails = kind in ("dev", "peer", "virtual", "cycle", "cross")
        code, out, err, tree, requests = run_comparison(
            npm, binary, log, project, args, catalog_route(packages), fails)
        if code != int(fails):
            raise AssertionError((log, code, err))
        if fails:
            if "--json" in options and json.loads(out)["error"]["code"] != "ERESOLVE":
                raise AssertionError((log, out))
            report = tree["cache/_logs/<RUN>-eresolve-report.txt"][2]
            if any(path.endswith(".tgz") for _, path, _, _ in requests):
                raise AssertionError((log, requests))
            if kind == "virtual":
                for line in [b"While resolving: gamma@1.0.0", b'peerOptional delta@"1.0.0" from gamma@1.0.0',
                             b'optional gamma@"1.0.0" from the root project']:
                    if line not in report:
                        raise AssertionError((log, line, report))
            elif kind in ("cycle", "cross"):
                source = b'optional beta@"^2.0.0"' if kind == "cycle" else b'peerOptional beta@"*"'
                found, rest = report.split(b"\nCould not resolve dependency:\n")
                explanation = source + b" from alias@1.2.0"
                original = b'alias@"npm:alpha@1" from the root project'
                counts = (found.count(explanation), found.count(original), rest.count(explanation), rest.count(original))
                if counts != ((2, 1, 0, 0) if kind == "cycle" else (1, 0, 2, 2)):
                    raise AssertionError((log, counts, report))
            elif b"While resolving:" in report or b"Found: epsilon@1." not in report:
                raise AssertionError((log, report))
        elif "--color=always" not in options:
            if kind == "order":
                if b'peerOptional zeta@"^1.2.0" from epsilon@1.0.0' not in err or b"1 more (beta)" not in err:
                    raise AssertionError((log, err))
            elif err != b"npm warn ERESOLVE overriding peer dependency\n":
                raise AssertionError((log, err))

    cases = list(product(report_cases(), [[], ["--json"], ["--json", "--package-lock-only"], ["--color=always"]]))
    if len(cases) != 32:
        raise AssertionError(len(cases))
    with ThreadPoolExecutor(worker_count()) as pool:
        list(pool.map(check, enumerate(cases)))
    print(f"Peer origins: {len(cases)} CLI comparisons of file reports, warnings and installed projects.")
