"""Arborist build-ideal-tree.js #fixDepFlags and peerOptional resolution after pruning."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import tempfile

from check_cli import worker_count
from check_data import json_equal
from check_ideal import example
from check_ideal_disk import collect_disk
from check_ls import files
from check_patch_cycle import capture
from check_peer_scope import catalog_route
from check_registry_cli import pair
from check_reify import install
from mock_registry import Registry, compare_results


PARENT = "node_modules/parent"
PLUGIN = PARENT + "/node_modules/plugin"
HOST = "node_modules/host"
INNER = PARENT + "/" + HOST
STRATEGIES = ["hoisted", "nested", "shallow"]


def fixture(origin, version, optional, strategy):
    deps = {"parent": "1"}
    if version:
        deps["host"] = version
    root = {"name": "app", "version": "1.0.0", "dependencies": deps}
    plugin = {"peerDependencies": {"host": "2"}}
    if optional:
        plugin["peerDependenciesMeta"] = {"host": {"optional": True}}
    table = {"parent": {"1.0.0": {"dependencies": {"plugin": "1"}}}, "plugin": {"1.0.0": plugin},
             "host": {"1.0.0": {}, "2.0.0": {"dependencies": {"child": "1"}}}, "child": {"1.0.0": {}}}
    nodes = {"node_modules/unused": {"name": "unused", "version": "1.0.0"}} if origin == "actual" else {}
    job = example(deps, table, nodes=nodes, options={"save": True, "installStrategy": strategy})
    data = files({"": root, **nodes})
    if origin == "virtual":
        job["lock"] = {"name": "app", "version": "1.0.0", "lockfileVersion": 3, "requires": True,
                       "packages": {"": root}}
        data["project/package-lock.json"] = json.dumps(job["lock"])
    return job, data, table


def scenarios():
    return list(product(["fresh", "actual", "virtual"], ["1", "2", None], [True, False], STRATEGIES))


def repair(origin, version, optional, _strategy):
    return origin != "fresh" and version == "1" and optional


def check_fallback_trees(npm, env, binary):
    cases = scenarios()
    fresh = {}
    repairs = 0
    jobs = collect_disk(npm, env, binary, [fixture(*key)[0] for key in cases])
    for key, (_, a, b) in zip(cases, jobs, strict=True):
        if not repair(*key):
            if a[0] or not json_equal(a, b):
                raise AssertionError((key, a, b))
            if key[0] == "fresh":
                fresh[key[1:]] = a
            continue
        repairs += 1
        edge = ["peerOptional", "host", "2", "2"]
        if (a[:2] != [None, []] or set(a[2]) != {"", HOST, PARENT, PLUGIN}
                or a[2][PLUGIN][9] != [edge + [HOST, "INVALID", False]]
                or not json_equal(b, fresh[key[1:]]) or b[2][INNER][2] != "2.0.0"
                or b[2][PLUGIN][9] != [edge + [INNER, None, False]]):
            raise AssertionError((key, a, b))
    if (len(cases), repairs) != (54, 6):
        raise AssertionError((len(cases), repairs))
    print("Optional peer fallback: 48 matching trees, 6 invalid ancestor edges and fresh resolutions checked.")


def project(row):
    return {k: v for k, v in row[3].items() if k.startswith("project/")}


def replay(key, npm, binary, isolated_env, server, label):
    origin, version, optional, strategy = key
    fresh = install("install", fixture("fresh", version, optional, strategy)[1])
    initial = install("install", fixture(*key)[1])
    flags = ["--json", "--no-fund", "--no-progress", "--ignore-scripts", "--no-audit", "--maxsockets=1",
             "--install-strategy=" + strategy]
    steps = [(cmd, None) for cmd in ("install", "ci", "prune", "install", "ci")]
    original = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        _, (reference,) = capture(root, server, isolated_env, fresh, original, steps[:1], flags, label, "new")
        before, old = capture(root, server, isolated_env, initial, original, steps, flags, label, "npm")
        again, fixed = capture(root, server, isolated_env, initial, [binary], steps, flags, label, "vnpm")
    if before != again or reference[0] or reference[2]:
        raise AssertionError((key, "different initial projects or fresh install failed", reference[:3]))
    # Keep the same path, registry, cache, streams and download order as a clean install.
    # A preexisting unused package adds just its removal event.
    summary = json.loads(reference[1])
    if origin == "actual":
        summary["remove"] = [{"name": "unused", "version": "1.0.0",
                              "path": str(root / "project/node_modules/unused")}]
        summary["removed"] = 1
    expected = (reference[0], (json.dumps(summary, indent=2) + "\n").encode(), *reference[2:])
    compare_results(label, expected, fixed[0])
    child = {"hoisted": "", "shallow": PARENT + "/", "nested": INNER + "/"}[strategy] + "node_modules/child"
    base = [PARENT, PLUGIN, HOST]
    # ci visits the locked children in reverse order within each parent.
    full = [PARENT, PLUGIN, INNER] + ([child, HOST] if child.startswith(PARENT + "/") else [HOST, child])

    def event(loc):
        return {"name": loc.split("/")[-1], "version": "2.0.0" if loc == INNER else "1.0.0",
                "path": str(root / "project" / loc)}

    for i, ((cmd, _), a, b) in enumerate(zip(steps, old, fixed, strict=True)):
        if a[0] or a[2] or b[0] or b[2] or project(a) != project(old[0]) or project(b) != project(reference):
            raise AssertionError((key, cmd, a[:3], b[:3], "project changed during replay"))
        for row, locations in [(a, base), (b, full)]:
            if i == 0 and row is b:
                continue  # Compared against the complete fresh result above.
            added = [event(loc) for loc in locations] if cmd == "ci" or i == 0 else []
            removed = summary["remove"] if not i else []
            events = {"add": added, "added": len(added), "audited": 0, "change": [], "changed": 0,
                      "funding": 0, "remove": removed, "removed": len(removed)}
            if row[1] != (json.dumps(events, indent=2) + "\n").encode():
                raise AssertionError((key, cmd, row[1], events))
            paths = [r[1] for r in row[4]]
            if cmd == "ci" or i == 0:
                archives = ["/parent/-/parent-1.0.0.tgz", "/host/-/host-1.0.0.tgz", "/plugin/-/plugin-1.0.0.tgz"]
                if row is b:
                    archives.append("/host/-/host-2.0.0.tgz")
                    archives.insert(2 if strategy == "hoisted" else 4, "/child/-/child-1.0.0.tgz")
                requested = (["/parent", "/host", "/plugin", "/child"] if i == 0 else []) + archives
            else:
                requested = ["/host", "/child"] if row is a else []
            if paths != requested:
                raise AssertionError((key, cmd, requested, paths))
    for file in ("package-lock.json", "node_modules/.package-lock.json"):
        old_packages = json.loads(old[0][3]["project/" + file][2])["packages"]
        packages = json.loads(fixed[0][3]["project/" + file][2])["packages"]
        if (set(old_packages) != {HOST, PARENT, PLUGIN} | ({""} if file == "package-lock.json" else set())
                or set(packages) != set(old_packages) | {INNER, child} or packages[INNER]["version"] != "2.0.0"
                or packages[child]["version"] != "1.0.0" or packages[HOST]["version"] != "1.0.0"):
            raise AssertionError((key, file, packages, old_packages))


def check_fallback_install(npm, binary, isolated_env):
    def run(item):
        i, key = item
        _, data, table = fixture(*key)
        label = f"fallback-{i}"
        serve = catalog_route(table)
        with Registry(serve) as server:
            if repair(*key):
                replay(key, npm, binary, isolated_env, server, label)
                return 1
            cmd = "install --no-fund --no-progress --maxsockets=1 --install-strategy=" + key[-1]
            case = install(cmd, data)
            a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env, shared_registry=server)
            compare_results(label, a, b)
            if a[0]:
                raise AssertionError((key, a[:3]))
            return 0

    with ThreadPoolExecutor(worker_count()) as pool:
        results = list(pool.map(run, enumerate(scenarios())))
    if (len(results), sum(results)) != (54, 6):
        raise AssertionError(results)
    print("Optional peer fallback: 48 matching installs, 6 original and repaired installs with 24 replay steps.")
