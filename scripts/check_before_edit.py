"""build-ideal-tree.js #initTree runs before #applyUserRequestsToNode."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from itertools import product
import json

from check_cli import worker_count
from check_data import json_equal
from check_ideal import example
from check_ideal_disk import collect_disk
from check_ls import files
from check_peer_scope import catalog_route
from check_registry_cli import pair
from check_reify import install
from mock_registry import compare_results


REQUESTS = {
    "rm": ({"rm": ["owner"]}, "rm owner"),
    "add": ({"add": ["owner@1"]}, "install owner@1"),
    "change": ({"add": ["owner@2"]}, "install owner@2"),
    "update": ({"update": ["owner"]}, "update owner"),
}
HOST = "node_modules/host"


@dataclass(frozen=True)
class Scenario:
    locked: bool
    action: str
    installed: str | None
    keeper: str | None
    child: str
    strategy: str

    @property
    def fails(self):
        return self.action in ("add", "update") and self.child == "3"

    @property
    def replaces(self):
        return (self.action == "rm" and self.keeper == "*" and self.installed is not None and self.child == "2"
                and self.strategy == "hoisted")

    def fixture(self):
        deps = {} if self.action == "add" else {"owner": "1"}
        owner = {"dependencies": {"host": self.child}}
        other = {"dependencies": {"host": self.keeper or "*"}}
        table = {"host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}},
                 "owner": {"1.0.0": owner, "2.0.0": {}}, "other": {"1.0.0": other}}
        nodes = {"node_modules/owner": {"name": "owner", "version": "1.0.0", **owner}}
        if self.keeper:
            deps["other"] = "1"
            nodes["node_modules/other"] = {"name": "other", "version": "1.0.0", **other}
        if self.installed:
            nodes[HOST] = {"name": "host", "version": self.installed}
        req, cmd = REQUESTS[self.action]
        doc = example(deps, table, nodes=nodes, requests=req,
                      options={"save": True, "installStrategy": self.strategy})
        data = files({"": doc["pkg"], **nodes})
        if self.locked:
            records = {k: {p: v for p, v in val.items() if p != "name"} for k, val in nodes.items()}
            doc["lock"] = {"name": "app", "version": "1.0.0", "lockfileVersion": 3, "requires": True,
                           "packages": {"": doc["pkg"], **records}}
            data["project/package-lock.json"] = json.dumps(doc["lock"])
        command = cmd + " --save --no-fund --no-progress --maxsockets=1 --install-strategy=" + self.strategy
        return doc, install(command, data), table


def cases():
    return [Scenario(*row) for row in product([False, True], REQUESTS, ["1.2.0", None], ["*", "1", None],
                                             ["2", "3"], ["hoisted", "nested"])]


def check_before_edit_trees(npm, env, binary):
    keys = cases()
    jobs = collect_disk(npm, env, binary, [key.fixture()[0] for key in keys])
    counts = [0, 0]
    for key, (_, a, b) in zip(keys, jobs, strict=True):
        if not json_equal(a, b) or (a[0][0] if a[0] else None) != ("ETARGET" if key.fails else None):
            raise AssertionError((key, a, b))
        if key.replaces and (set(b[2]) != {"", "node_modules/other", HOST} or b[2][HOST][2] != "2.0.0"):
            raise AssertionError((key, b[2]))
        counts[key.fails] += 1
    if counts != [144, 48]:
        raise AssertionError(counts)
    print("Pre-edit queue: 144 resolved and 48 rejected disk trees match.")


def check_before_edit_install(npm, binary, isolated_env):
    def run(item):
        i, key = item
        _, case, table = key.fixture()
        label = f"before-edit-{i}"
        a, b = pair("install_registry", (label, (case, catalog_route(table))), npm, binary, isolated_env)
        compare_results(label, a, b)
        if b[0] != int(key.fails):
            raise AssertionError((key, b[:3]))
        if key.replaces:
            paths = [r[1] for r in b[4]]
            if paths != ["/host", "/host/-/host-2.0.0.tgz"]:
                raise AssertionError((key, paths))
            for file in ("package-lock.json", "node_modules/.package-lock.json"):
                nodes = json.loads(b[3]["project/" + file][2])["packages"]
                if "node_modules/owner" in nodes or nodes[HOST]["version"] != "2.0.0":
                    raise AssertionError((key, file, nodes))
            if json.loads(b[3]["project/" + HOST + "/package.json"][2])["version"] != "2.0.0":
                raise AssertionError((key, b[:3]))
        return b[0]

    with ThreadPoolExecutor(worker_count()) as pool:
        results = list(pool.map(run, enumerate(cases())))
    if (results.count(0), results.count(1)) != (144, 48):
        raise AssertionError(results)
    print("Pre-edit queue: 144 successful and 48 failing commands match, including rm with a shared provider.")
