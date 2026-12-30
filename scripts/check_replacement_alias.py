"""place-dep.js pruneForReplacement on an alias that requires its own slot name."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
from pathlib import Path
import json

from check_cli import worker_count
from check_data import json_equal
from check_ideal import collect, example
from check_ideal_disk import collect_disk
from check_install_registry import route
from check_ls import files
from check_patch_cycle import observe_sequence
from check_reify import install
from check_registry_cli import pair
from mock_registry import Registry, compare_results


SLOT = "node_modules/host"
INNER = SLOT + "/" + SLOT
ADD = "host@npm:leaf@1"
FLAGS = ["--ignore-scripts", "--no-audit", "--no-fund", "--maxsockets=1", "--json"]


def ideal_cases():
    fields = {"prod": "dependencies", "dev": "devDependencies",
              "optional": "optionalDependencies", "peer": "peerDependencies"}
    previous = [None, *product(["host", "leaf"], ["1.0.0", "1.2.0", "2.0.0"])]
    for owner, strategy, required in product(
            ["prod", "dev", "optional", "peer", "dev-peer", "dev-optional"],
            ["hoisted", "nested"], ["1", "2", None]):
        root = {fields[key]: {"host": "1"} for key in owner.split("-")}
        child = {"dependencies": {"host": required}} if required else {}
        docs = {"host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}}, "leaf": {"1.0.0": child}}
        for old in previous:
            nodes = {} if old is None else {SLOT: {"name": old[0], "version": old[1]}}
            yield (owner, strategy, required, old), example({}, docs, extra=root, nodes=nodes,
                options={"installStrategy": strategy}, requests={"add": [ADD]})


def alias_peers():
    fields = {"prod": "dependencies", "dev": "devDependencies",
              "optional": "optionalDependencies", "peer": "peerDependencies"}
    for owner, mode, child, old in product(
            ["prod", "dev", "optional", "peer", "dev-peer"],
            [{}, {"installStrategy": "nested"}, {"strictPeerDeps": True}],
            ["1", "2", "^1.2.0"], [None, "host", "leaf"]):
        root = {"dependencies": {"addon": "1"}}
        for key in owner.split("-"):
            root.setdefault(fields[key], {})["host"] = "^1" if key == "prod" else "1"
        meta = {"dependencies": {"host": child}}
        docs = {"host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}}, "leaf": {"1.0.0": meta},
                "addon": {"1.0.0": {"peerDependencies": {"host": "*"}}}}
        nodes = {}
        if old == "leaf":
            nodes[SLOT] = {"name": old, "version": "1.0.0", **meta}
        elif old == "host":
            nodes[SLOT] = {"name": old, "version": "1.2.0"}
        request = {"add": [ADD]}
        if owner == "dev-peer":
            request["saveType"] = "dev"
        # An installed provider can already satisfy the peer-only root.
        conflict = child != "1" and (owner, old) != ("peer", "host")
        yield conflict, example({}, docs, extra=root, nodes=nodes, options=mode, requests=request)


def check_alias_peers(npm, env, binary):
    labels, cases = zip(*alias_peers(), strict=True)
    for conflict, (d, expected, got) in zip(labels, collect_disk(npm, env, binary, cases), strict=True):
        if not json_equal(expected, got):
            raise AssertionError((d, expected, got))
        if conflict:
            if got != [["ERESOLVE", "could not resolve", ["peer", "host", "*"], None], [], None]:
                raise AssertionError((d, got))
        elif got[0] or SLOT not in got[2]:
            raise AssertionError((d, "required slot absent", got))
    if (len(labels), sum(labels)) != (135, 84):
        raise AssertionError(labels)
    print("Alias peer rechecks: 84 placement failures and 51 installed trees match.")


    # A successful independent placement must not substitute a different
    # package. Compare against a clean reference without an explicit add.
    controls = []
    for peer, opts, old in product(["1", "*"], [{}, {"installStrategy": "nested"}], [None, "host", "leaf"]):
        meta = {"dependencies": {"host": "2"}}
        docs = {"host": {"1.0.0": {}, "1.2.0": {}, "2.0.0": {}}, "leaf": {"1.0.0": meta},
                "addon": {"1.0.0": {"peerDependencies": {"host": peer}}}}
        nodes = {} if not old else {SLOT: {"name": old, "version": "1.2.0" if old == "host" else "1.0.0",
                                           **(meta if old == "leaf" else {})}}
        mode = {**opts, "force": peer == "*"}
        controls.append(example({"addon": "1", "host": "npm:leaf@1"}, docs, options=mode))
        controls.append(example({"addon": "1", "host": "^1"}, docs, options=mode, nodes=nodes,
                                requests={"add": [ADD]}))
    trials = collect_disk(npm, env, binary, controls)
    for (_, clean, candidate), (d, bad, good) in zip(trials[::2], trials[1::2], strict=True):
        if (not json_equal(clean, candidate) or clean[:2] != [None, []] or clean[2][SLOT][1] != "leaf"
                or clean[2][INNER][1:3] != ["host", "2.0.0"] or not json_equal(clean[2], good[2])):
            raise AssertionError((d, clean, candidate, good))
        forced = d["options"]["force"]
        warnings = [["ERESOLVE", "host", "*"]] if forced else []
        if bad[:2] != [None, warnings] or good[:2] != bad[:2]:
            raise AssertionError((d, bad, good))
        if forced:
            missing = ["prod", "host", "npm:leaf@1", "npm:leaf@1", None, "MISSING", False]
            if SLOT in bad[2] or missing not in bad[2][""][9]:
                raise AssertionError((d, bad))
        elif bad[2][SLOT][1:3] != ["host", "1.2.0"] or INNER in bad[2]:
            raise AssertionError((d, bad))
    print("Alias peer identity: 12 clean controls, 6 wrong-package and 6 missing upstream slots checked separately.")


def check_alias_tree(npm, env, binary):
    labels, cases = zip(*ideal_cases())
    actual = collect(npm, env, binary, list(cases))
    controls = {}
    matched = repaired = 0
    for key, (_, upstream, lean) in zip(labels, actual, strict=True):
        owner, strategy, required, old = key
        base = (owner, strategy, required)
        if old is None:
            controls[base] = upstream
        # For peers an already satisfying peer can also be kept. List
        # the exact replacements that exhibit a missing required edge.
        detached = (old is not None and required == "2" and owner != "optional" and
                    (owner != "peer" or old[1] == "2.0.0" or old == ("leaf", "1.0.0")))
        if not detached:
            if not json_equal(upstream, lean):
                raise AssertionError((key, upstream, lean))
            matched += 1
            continue
        broken = [owner.split("-")[0], "host", "npm:leaf@1", "npm:leaf@1", None, "MISSING", False]
        if (upstream[:2] != [None, []] or list(upstream[2]) != [""]
                or not json_equal(upstream[2][""][9], [broken])):
            raise AssertionError((key, "upstream replacement", upstream))
        # Compare the entire new graph to the independent npm tree built
        # without a previous node. Do not exempt missing required edges.
        if (not json_equal(lean, controls[base]) or lean[2][SLOT][:3] != ["host", "leaf", "1.0.0"]
                or lean[2][INNER][:3] != ["host", "host", "2.0.0"]):
            raise AssertionError((key, "replacement vs clean tree", controls[base], lean))
        repaired += 1
    if (matched, repaired) != (198, 54):
        raise AssertionError((matched, repaired))
    print(f"Alias replacement: {matched} ideal trees match, {repaired} upstream missing edges checked separately.")


def replacement_summaries(npm, layout, clean, actual):
    # Only paths under this test's private project root can vary.
    def project(stdout):
        first = Path(json.loads(stdout)["add"][0]["path"])
        rel = first.relative_to(npm.parent).parts
        if rel[1:4] != ("fixture", "project", "node_modules") or ".." in rel:
            raise AssertionError(first)
        return str(npm.parent.joinpath(*rel[:3]))

    def summary(add, change, remove):
        obj = dict(add=add, added=len(add), audited=0, change=change, changed=len(change),
                   funding=0, remove=remove, removed=len(remove))
        return (json.dumps(obj, indent=2) + "\n").encode()

    root = project(actual)
    if layout == "linked":
        return summary([], [], []), clean.replace(project(clean).encode(), root.encode())
    slot = {"name": "host", "version": "1.2.0", "path": f"{root}/{SLOT}"}
    inner = {"name": "host", "version": "2.0.0", "path": f"{root}/{INNER}"}
    change = {"from": slot, "to": {**slot, "version": "1.0.0"}}
    return summary([], [], [slot]), summary([inner], [change], [])


def check_alias_install(npm, binary, isolated_env):
    sources = {
        "host": route({"name": "host", "version": "2.0.0"}, url="{URL}host/-/host-2.0.0.tgz"),
        "leaf": route({"name": "leaf", "version": "1.0.0", "dependencies": {"host": "2"}},
                      url="{URL}leaf/-/leaf-1.0.0.tgz"),
    }

    def serve(url, method, path, headers, body):
        return sources[path.split("/")[1]](url, method, path, headers, body)

    def run(item):
        layout, field = item
        label = f"alias-replacement-{layout}-{field}"
        app = {"name": "app", "version": "1.0.0", field: {"host": "1"}}
        flags = [*FLAGS, "--install-strategy=" + layout]
        command = "install " + ADD
        prior = files({"": app, SLOT: {"name": "host", "version": "1.2.0"}})
        case = install(command + " --no-fund --maxsockets=1 --install-strategy=" + layout, prior)
        # Registry URLs determine linked store directory names. Use the
        # very same listener for clean trees and replacements, retaining
        # exact links, cache keys, and bytes of both locks.
        with Registry(serve) as server:
            _, control = observe_sequence(npm, binary, isolated_env, label, serve,
                install(command, files({"": app})), [(command, None), ("ci", None)], flags,
                shared_registry=server)
            if any(row[0] for row in control):
                raise AssertionError((label, "clean install", [row[:3] for row in control]))
            a, b = pair("install_registry", (label, (case, serve)), npm, binary,
                        isolated_env, shared_registry=server)
        if a[0] or b[0] or a[2] != control[0][2] or b[2] != control[0][2]:
            raise AssertionError((label, a[:3], b[:3]))
        def packages(row):
            return json.loads(row[3]["project/package-lock.json"][2])["packages"]
        if (list(packages(a)) != [""] or any(path.startswith("project/node_modules/")
                and path.endswith("/package.json") for path in a[3])
                or any(req[1].endswith(".tgz") for req in a[4])):
            raise AssertionError((label, "expected missing upstream alias", packages(a)))
        if field == "optionalDependencies":
            if [(r[0], r[1]) for r in a[4]] != [("GET", "/leaf"), ("GET", "/host")]:
                raise AssertionError((label, "upstream prefetch", a[4]))
            compare_results(label, (*a[:4], a[4][:1]), b)
            return
        result = packages(b)
        if (result[SLOT]["name"] != "leaf" or result[SLOT]["version"] != "1.0.0"
                or result[INNER]["version"] != "2.0.0"):
            raise AssertionError((label, result))
        removed, replaced = replacement_summaries(npm, layout, control[0][1], b[1])
        if a[1] != removed or a[4] != control[0][4][:2]:
            raise AssertionError((label, "upstream removal", a[1], a[4]))
        compare_results(label, (0, replaced, *control[0][2:]), b)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        owners = ["dependencies", "devDependencies", "optionalDependencies"]
        list(pool.map(run, product(["hoisted", "nested", "linked"], owners)))
    print("Alias installation: 18 clean install and ci steps match, "
          "6 required replacements and 3 optional prefetch differences checked separately.")
