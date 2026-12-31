"""build-ideal-tree.js #initTree, #buildDepStep and reify of reused descendants."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from itertools import product
import json

from check_cli import worker_count
from check_data import json_equal
from check_ideal import example
from check_ideal_disk import collect_disk
from check_ls import files
from check_patch_cycle import observe_sequence
from check_peer_scope import catalog_route
from check_registry_cli import pair
from check_reify import install
from mock_registry import Registry, compare_results


PARENT, CHILD, LEAF = ("node_modules/" + name for name in ("parent", "child", "leaf"))
KINDS = {"dependencies": "prod", "optionalDependencies": "optional", "peerDependencies": "peer"}


@dataclass(frozen=True)
class Scenario:
    locked: bool
    field: str
    old: str | None
    strategy: str

    @property
    def repair(self):
        return self.old == "1.0.0" or (not self.old and self.field != "optionalDependencies")

    @property
    def location(self):
        if self.strategy == "nested" and self.field != "peerDependencies":
            return CHILD + "/" + LEAF
        return LEAF

    def fixture(self):
        root = {"name": "app", "version": "1.0.0", "dependencies": {"parent": "1"}}
        child = {self.field: {"leaf": "2"}}
        nodes = {CHILD: {"name": "child", "version": "1.0.0", **child}}
        if self.old:
            nodes[LEAF] = {"name": "leaf", "version": self.old}
        docs = {"parent": {"1.0.0": {"dependencies": {"child": "1"}}},
                "child": {"1.0.0": child}, "leaf": {"1.0.0": {}, "2.0.0": {}}}
        doc = example(root["dependencies"], docs, nodes=nodes, options={"save": True, "installStrategy": self.strategy})
        data = files({"": root, **nodes})
        if self.locked:
            packages = {k: {key: val for key, val in v.items() if key != "name"} for k, v in nodes.items()}
            doc["lock"] = {"name": "app", "version": "1.0.0", "lockfileVersion": 3,
                           "requires": True, "packages": {"": root, **packages}}
            data["project/package-lock.json"] = json.dumps(doc["lock"])
        return doc, data, docs


def cases():
    return [Scenario(*row) for row in product([False, True], KINDS, [None, "1.0.0", "2.0.0"], ["hoisted", "nested"])]


def check_inherited_trees(npm, env, binary):
    scenarios = cases()
    jobs = [key.fixture()[0] for key in scenarios]
    repaired = 0
    for key, (_, a, b) in zip(scenarios, collect_disk(npm, env, binary, jobs), strict=True):
        if not key.repair:
            if not json_equal(a, b):
                raise AssertionError((key, a, b))
            continue
        repaired += 1
        kind = KINDS[key.field]
        old = [kind, "leaf", "2", "2", LEAF if key.old else None, "INVALID" if key.old else "MISSING", False]
        new = [kind, "leaf", "2", "2", key.location, None, False]
        if (a[:2] != [None, []] or b[:2] != a[:2] or a[2][CHILD][9] != [old] or b[2][CHILD][9] != [new]
                or set(a[2]) != {"", PARENT, CHILD} | ({LEAF} if key.old else set())
                or set(b[2]) != {"", PARENT, CHILD, key.location} or b[2][key.location][1:3] != ["leaf", "2.0.0"]
                or (key.old and a[2][LEAF][2] != key.old)):
            raise AssertionError((key, a, b))
        for loc in ("", PARENT, CHILD):
            expected = list(a[2][loc])
            if loc == CHILD:
                expected[9] = [new]
            if not json_equal(expected, b[2][loc]):
                raise AssertionError((key, loc, expected, b[2][loc]))
    if (len(jobs), repaired) != (36, 20):
        raise AssertionError((len(jobs), repaired))
    print("Reused packages: 16 disk trees match, 20 missing or invalid edges and repairs checked separately.")


def check_repair(key, row, repaired):
    code, out, err, tree, requests = row
    summary = json.loads(out)
    scope = next(e["path"] for e in summary["add"] if e["name"] == "parent").removesuffix(PARENT)
    leaf = key.location if repaired else LEAF

    def event(loc, version):
        return {"name": loc.split("/")[-1], "path": scope + loc, "version": version}

    changes = {"add": [event(PARENT, "1.0.0")], "change": [], "remove": []}
    paths = ["/parent", "/parent/-/parent-1.0.0.tgz"]
    versions = {PARENT: "1.0.0", CHILD: "1.0.0"}
    if repaired:
        versions[leaf] = "2.0.0"
        paths.insert(1, "/leaf")
        paths.insert(2 if not key.old and leaf == LEAF else 3, "/leaf/-/leaf-2.0.0.tgz")
        if key.old and leaf == LEAF:
            changes["change"].append({"from": event(LEAF, key.old), "to": event(leaf, "2.0.0")})
        else:
            changes["add"].insert(0 if leaf == LEAF else 1, event(leaf, "2.0.0"))
            if key.old:
                changes["remove"].append(event(LEAF, key.old))
    elif key.old:
        versions[LEAF] = key.old
    counts = {"added": len(changes["add"]), "changed": len(changes["change"]), "removed": len(changes["remove"])}
    if (code or err or summary != {**changes, **counts, "funding": 0, "audited": 0}
            or [path for _, path, _, _ in requests] != paths):
        raise AssertionError((key, repaired, code, out, err, requests))
    manifests = {k.removeprefix("project/").removesuffix("/package.json"): json.loads(v[2])
                 for k, v in tree.items() if k.startswith("project/node_modules/") and k.endswith("/package.json")}
    if set(manifests) != set(versions) or manifests[CHILD][key.field] != {"leaf": "2"}:
        raise AssertionError((key, manifests))
    for file in ("package-lock.json", "node_modules/.package-lock.json"):
        packages = json.loads(tree["project/" + file][2])["packages"]
        if set(packages) != set(versions) | ({""} if file == "package-lock.json" else set()):
            raise AssertionError((key, file, packages))
        if packages[CHILD][key.field] != {"leaf": "2"}:
            raise AssertionError((key, file, packages[CHILD]))
        for loc, version in versions.items():
            if packages[loc]["version"] != version or manifests[loc]["version"] != version:
                raise AssertionError((key, file, loc, packages[loc], manifests[loc]))


def check_inherited_install(npm, binary, isolated_env):
    def run(item):
        i, key = item
        _, data, docs = key.fixture()
        label = f"inherited-{i}"
        serve = catalog_route(docs)
        strategy = " --install-strategy=" + key.strategy
        case = install("install --maxsockets=1 --no-fund --no-progress" + strategy, data)
        with Registry(serve) as server:
            a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env, shared_registry=server)
            if not key.repair:
                compare_results(label, a, b)
                if a[0] or any(r[1].startswith("/leaf") for r in a[4]):
                    raise AssertionError((label, a[:3], a[4]))
                return 0
            check_repair(key, a, False)
            check_repair(key, b, True)
            locked = {"project/package.json": data["project/package.json"],
                      "project/package-lock.json": b[3]["project/package-lock.json"][2]}
            steps = [(cmd + strategy, None) for cmd in ("ci", "install", "ci")]
            _, rows = observe_sequence(npm, binary, isolated_env, label, serve, install("ci", locked), steps,
                ["--json", "--ignore-scripts", "--no-audit", "--no-fund", "--maxsockets=1"], shared_registry=server)

            def project(row):
                return {k: v for k, v in row[3].items() if k.startswith("project/")}

            for row in rows:
                if row[0] or project(row) != project(b):
                    raise AssertionError((key, "replay changed project", row[:3]))
            return len(rows)

    with ThreadPoolExecutor(worker_count()) as pool:
        results = list(pool.map(run, enumerate(cases())))
    if (len(results), results.count(0), results.count(3)) != (36, 16, 20):
        raise AssertionError(results)
    print("Reused packages: 16 exact installs, 20 repairs and 60 matching replay steps.")
