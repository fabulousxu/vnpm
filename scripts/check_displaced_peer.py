"""Arborist pruneForReplacement and install.js #8726 with a back edge."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import worker_count
from check_data import json_equal
from check_ideal import collect, example
from check_ls import files
from check_patch_cycle import observe_sequence
from check_peer_scope import catalog_route
from check_registry_cli import pair
from check_reify import install
from mock_registry import Registry, compare_results


CONSUMER = "node_modules/consumer"
NESTED = CONSUMER + "/node_modules/"
HOST = NESTED + "host"
POLICIES = {"": {}, " --strict-peer-deps": {"strictPeerDeps": True},
            " --install-strategy=nested": {"installStrategy": "nested"},
            " --legacy-peer-deps": {"legacyPeerDeps": True}}


def cases():
    # host@2 initially resolves from the root. Its child points to the
    # owner of the optional peer, so pruning the old dependency set can
    # circle back and detach the replacement before consumer is revisited.
    for name, child, optional, peer, flags in product(
            ["addon", "alias"], ["same", "other", "redirect", None],
            [False, True], [False, True], POLICIES):
        spec = "1" if name == "addon" else "npm:addon@1"
        deps = {name: spec, "consumer": "1"}
        addon = {"peerDependencies": {"host": "1"}}
        if peer:
            addon["peerDependenciesMeta"] = {"host": {"optional": True}}
        want = {"same": spec, "other": "2", "redirect": "npm:other@2", None: None}[child]
        newer = {"dependencies": {name: want}} if want else {}
        field = "optionalDependencies" if optional else "dependencies"
        docs = {"addon": {"1.0.0": addon, "2.0.0": {}},
                "consumer": {"1.0.0": {field: {"host": "2"}}},
                "host": {"1.0.0": {}, "2.0.0": newer},
                "alias": {"1.0.0": {}, "2.0.0": {}}, "other": {"1.0.0": {}, "2.0.0": {}}}
        repair = peer and not optional and child is not None and flags in ("", " --strict-peer-deps")
        yield (name, child, repair, flags), deps, docs


def check_displaced_trees(npm, env, binary):
    rows = list(cases())
    jobs = [example(deps, docs, options={"save": True, **POLICIES[key[-1]]}) for key, deps, docs in rows]
    repairs = 0
    for ((key, _, _), (_, a, b)) in zip(rows, collect(npm, env, binary, jobs), strict=True):
        name, child, repair, _ = key
        if not repair:
            if not json_equal(a, b):
                raise AssertionError((key, a, b))
            continue
        repairs += 1
        old = ["prod", "host", "2", "2", None, "MISSING", False]
        new = ["prod", "host", "2", "2", HOST, None, False]
        root = "node_modules/" + name
        if (a[:2] != [None, []] or b[:2] != a[:2] or set(a[2]) != {"", root, CONSUMER}
                or a[2][CONSUMER][9] != [old] or b[2][CONSUMER][9] != [new]
                or not json_equal(a[2][""], b[2][""]) or not json_equal(a[2][root], b[2][root])
                or b[2][HOST][1:3] != ["host", "2.0.0"]):
            raise AssertionError((key, a, b))
        target = root if child == "same" else NESTED + name
        pkg = {"same": "addon", "other": name, "redirect": "other"}[child]
        if (set(b[2]) != {*a[2], HOST, target} or b[2][HOST][9][0][4:] != [target, None, False]
                or b[2][target][1:3] != [pkg, "1.0.0" if child == "same" else "2.0.0"]):
            raise AssertionError((key, b))
    if (len(rows), repairs) != (128, 12):
        raise AssertionError((len(rows), repairs))
    print("Displaced peer: 116 ideal trees match and 12 missing required edges verified separately.")


def check_installation(key, a, b):
    name, child, _, _ = key
    root = "node_modules/" + name
    prefix = json.loads(a[1])["add"][0]["path"].removesuffix(CONSUMER)
    expected = [("/consumer/-/consumer-1.0.0.tgz", CONSUMER), ("/addon/-/addon-1.0.0.tgz", root)]
    new = []
    if child != "same":
        pkg = "other" if child == "redirect" else name
        new.append((f"/{pkg}/-/{pkg}-2.0.0.tgz", NESTED + name))
    new.append(("/host/-/host-2.0.0.tgz", HOST))
    for row, extra in [(a, []), (b, new)]:
        paths = [path for _, path in expected + extra]
        for file in ("package-lock.json", "node_modules/.package-lock.json"):
            packages = json.loads(row[3]["project/" + file][2])["packages"]
            locations = set(paths)
            if file == "package-lock.json":
                locations.add("")
            if set(packages) != locations or packages[CONSUMER]["dependencies"] != {"host": "2"}:
                raise AssertionError((key, file, packages))
            for path in paths:
                version = "2.0.0" if path.startswith(NESTED) else "1.0.0"
                manifest = json.loads(row[3]["project/" + path + "/package.json"][2])
                if packages[path]["version"] != version or manifest["version"] != version:
                    raise AssertionError((key, path, packages[path], manifest))
        events = [{"name": path.split("/")[-1], "version": "2.0.0" if path.startswith(NESTED) else "1.0.0",
                   "path": prefix + path} for path in [CONSUMER, *(x[1] for x in extra), root]]
        summary = {"add": events, "added": len(events), "audited": 0, "change": [], "changed": 0,
                   "funding": 0, "remove": [], "removed": 0}
        if row[:3] != (0, (json.dumps(summary, indent=2) + "\n").encode(), b""):
            raise AssertionError((key, row[:3], summary))
        downloads = [r[1] for r in row[4] if r[1].endswith(".tgz")]
        if downloads != [path for path, _ in expected + extra]:
            raise AssertionError((key, downloads))
    if b[4][:len(a[4])] != a[4] or len(b[4]) != len(a[4]) + len(new):
        raise AssertionError((key, "request order", a[4], b[4]))


def check_displaced_install(npm, binary, isolated_env):
    def run(job):
        i, (key, deps, docs) = job
        _, _, repair, flags = key
        label = f"displaced-{i}"
        serve = catalog_route(docs)
        initial = files({"": {"name": "app", "version": "1.0.0", "dependencies": deps}})
        case = install("install --maxsockets=1 --no-fund --no-progress" + flags, initial)
        with Registry(serve) as server:
            a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env,
                        shared_registry=server)
            if not repair:
                compare_results(label, a, b)
                return 0
            check_installation(key, a, b)
            # Start both CLIs from the repaired lock, without node_modules.
            # A bare replay must keep all package bytes and both lockfiles.
            locked = {**initial, "project/package-lock.json": b[3]["project/package-lock.json"][2]}
            steps = [(cmd + flags, None) for cmd in ("ci", "install", "ci")]
            _, rows = observe_sequence(npm, binary, isolated_env, label, serve, install("ci", locked),
                steps, ["--json", "--ignore-scripts", "--no-audit", "--no-fund", "--maxsockets=1"],
                shared_registry=server)
            def project(row):
                return {k: v for k, v in row[3].items() if k.startswith("project/")}
            for row in rows:
                if row[0] or project(row) != project(b):
                    raise AssertionError((key, "replay changed repaired tree", row[:3]))
            return len(rows)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        outcomes = list(pool.map(run, enumerate(cases())))
    if len(outcomes) != 128 or outcomes.count(0) != 116 or outcomes.count(3) != 12:
        raise AssertionError(outcomes)
    print("Displaced peer: 116 exact installs, 12 required repairs and 36 matching replay steps.")
