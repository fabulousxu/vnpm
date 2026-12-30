"""node.js replace/_changePath and build-ideal-tree.js processing of queued children."""

from itertools import product
import json
from pathlib import Path

from check_data import json_equal
from check_ideal import collect, example
from check_install_registry import route
from check_ls import files
from check_registry_cli import pair
from check_reify import install
from mock_registry import Registry, compare_results


NAMES = [("FOO", "foo"), ("foo", "Foo"), ("@Foo/bar", "@foo/BAR"), ("Foo", "Foo")]
SHAPES = ["same", "none", "remove", "bump", "add", "leaf", "missing"]
REQUESTS = ["install", "explicit", "update", "old-update", "old-add"]


def fixture(old, new, shape, command, layout):
    slot = "node_modules/" + old
    prior = {} if shape in ("add", "none") else {"dependencies": {"bar": "1"}}
    current = {} if shape in ("remove", "none") else {
        "dependencies": {"bar": "2" if shape == "bump" else "1"}}
    bar = {"dependencies": {"kid": "1"}} if shape in ("leaf", "missing") else {}
    nodes = {slot: {"name": old, "version": "1.0.0", **prior}}
    if prior:
        nodes[slot + "/node_modules/bar"] = {"name": "bar", "version": "1.0.0", **bar}
    if shape == "leaf":
        nodes[slot + "/node_modules/bar/node_modules/kid"] = {"name": "kid", "version": "1.0.1"}
    registry = {name: {"1.0.0": prior, "2.0.0": current} for name in (old, new)}
    registry["bar"] = {"1.0.0": bar, "2.0.0": {}}
    registry["kid"] = {"1.0.1": {}}
    dependencies = {old: "*"} if command.startswith("old-") else {new: "*" if command == "update" else "2"}
    requests = {}
    if command.endswith("update"):
        requests["update"] = [new]
    elif command in ("explicit", "old-add"):
        requests["add"] = [new + "@2"]
    return example(dependencies, registry, nodes=nodes, options={"installStrategy": layout}, requests=requests)


def scenarios():
    for (old, new), shape, cmd, layout in product(NAMES, SHAPES, REQUESTS, ("hoisted", "nested")):
        key = old, new, shape, cmd, layout
        yield key, fixture(*key)


def check_slot_tree(npm, env, binary):
    keys, cases = zip(*scenarios())
    if len(keys) != 280:
        raise AssertionError(len(keys))
    for key, (_, expected, actual) in zip(keys, collect(npm, env, binary, list(cases)), strict=True):
        if expected[:2] != [None, []] or not json_equal(expected, actual):
            raise AssertionError((key, expected, actual))
        old, new, shape, cmd, layout = key
        if old == new or cmd == "old-update":
            continue
        before, after = "node_modules/" + old, "node_modules/" + new
        tree = actual[2]
        if (any(loc == before or loc.startswith(before + "/") for loc in tree)
                or tree[after][:3] != [new, new, "2.0.0"]):
            raise AssertionError((key, "slot not replaced", tree))
        if shape in ("leaf", "missing"):
            bar = after + "/node_modules/bar"
            kid = (bar + "/" if layout == "nested" or shape == "leaf" else "") + "node_modules/kid"
            if tree[kid][2] != "1.0.1" or tree[bar][9] != [["prod", "kid", "1", "1", kid, None, False]]:
                raise AssertionError((key, "child lost after rename", tree))
    print(f"Slot replacement: {len(keys)} ideal trees match, including retained and pending descendants.")


def check_shadow_tree(npm, env, binary):
    keys = [(old, new, cmd, layout) for (old, new), cmd, layout in
            product(NAMES, REQUESTS, ("hoisted", "nested"))]
    cases = []
    for old, new, cmd, layout in keys:
        clean = fixture(old, new, "missing", cmd, layout)
        stale = "node_modules/" + old + "/node_modules/bar/node_modules/kid"
        cases.extend([clean, {**clean, "nodes": {**clean["nodes"], stale: {"name": "kid", "version": "2.0.0"}}}])
    outputs = collect(npm, env, binary, cases)
    repaired = matched = 0
    for key, (_, baseline, fresh), (_, expected, got) in zip(keys, outputs[::2], outputs[1::2], strict=True):
        if baseline[:2] != [None, []] or not json_equal(baseline, fresh):
            raise AssertionError((key, "fresh", baseline, fresh))
        if key[-1] == "nested":
            if expected[:2] != [None, []] or not json_equal(expected, got):
                raise AssertionError((key, "nested", expected, got))
            matched += 1
            continue
        # The higher copy cannot satisfy the incoming range, yet
        # canDedupe keeps it. Verify the exact invalid edge independently.
        bar, = [k for k, row in expected[2].items() if row[1] == "bar"]
        old = bar + "/node_modules/kid"
        if (expected[:2] != [None, []] or expected[2][old][2] != "2.0.0"
                or expected[2][bar][9] != [["prod", "kid", "1", "1", old, "INVALID", False]]
                or "node_modules/kid" in expected[2]):
            raise AssertionError((key, "upstream", expected))
        if (not json_equal(baseline, got) or got[2]["node_modules/kid"][2] != "1.0.1"
                or got[2][bar][9] != [["prod", "kid", "1", "1", "node_modules/kid", None, False]]):
            raise AssertionError((key, "repair vs clean", baseline, got))
        repaired += 1
    if (repaired, matched) != (20, 20):
        raise AssertionError((repaired, matched))
    print("Nested version: 40 fresh and 20 nested trees match, 20 invalid upstream trees checked separately.")


def repaired_install(npm, label, cmd, broken, actual, clean):
    empty = dict(add=[], added=0, audited=0, change=[], changed=0, funding=0, remove=[], removed=0)

    def encoded(obj):
        return (json.dumps(obj, indent=2) + "\n").encode()

    if broken[:3] != (0, encoded(empty), b"") or [(r[0], r[1]) for r in broken[4]] != [("GET", "/kid")]:
        raise AssertionError((label, "upstream", broken[:3], broken[4]))
    parent = "node_modules/bar"
    slot = parent + "/node_modules/kid"
    old = "project/" + slot
    prior = {"name": "kid", "version": "2.0.0"}
    retained = {"project/" + parent + "/node_modules": ("dir",)}
    installed = {old: ("dir",), old + "/package.json": ("file", 0o644, json.dumps(prior).encode())}
    if not (retained | installed).items() <= broken[3].items() or "project/node_modules/kid" in broken[3]:
        raise AssertionError((label, "missing stale version"))
    for name in ("package-lock.json", "node_modules/.package-lock.json"):
        lock = broken[3].get("project/" + name)
        if "--dry-run" in cmd:
            if lock is not None:
                raise AssertionError((label, name))
            continue
        packages = json.loads(lock[2])["packages"]
        if (packages[parent]["dependencies"] != {"kid": "1.0.0"} or packages[slot] != {"version": "2.0.0"}
                or "node_modules/kid" in packages):
            raise AssertionError((label, "invalid upstream lock", packages))

    # Compare the entire final snapshot, including cache and lock bytes,
    # with npm on the same listener starting without the stale version.
    # Removal leaves the empty parent directory. Previews leave both files
    # and directories in place and --package-lock-only omits the edit list.
    if "--dry-run" in cmd or "--package-lock-only" in cmd:
        retained.update(installed)
    summary = empty
    if "--package-lock-only" not in cmd:
        path = Path(json.loads(actual[1])["add"][0]["path"])
        rel = path.relative_to(npm.parent).parts
        if rel[1:] != ("fixture", "project", "node_modules", "kid") or ".." in rel:
            raise AssertionError((label, path))
        root = path.parent.parent
        added = {"name": "kid", "version": "1.0.0", "path": str(path)}
        removed = {**prior, "path": str(root / slot)}
        summary = {**empty, "add": [added], "added": 1, "remove": [removed], "removed": 1}
    expected = (0, encoded(summary), b"", clean[3] | retained, clean[4])
    compare_results(label + " vs npm without stale copy", expected, actual)


def check_shadow_install(npm, binary, isolated_env):
    commands = ["install", "update kid", "install --package-lock-only", "install --dry-run"]
    matched = repaired = 0
    for i, (cmd, layout, new) in enumerate(product(commands, ["hoisted", "nested"], ["1.0.0", "3.0.0"])):
        serve = route({"name": "kid", "version": new}, url="{URL}kid/-/kid-" + new + ".tgz")
        tree = {"": {"name": "app", "version": "1.0.0", "dependencies": {"bar": "1"}},
                "node_modules/bar": {"name": "bar", "version": "1.0.0", "dependencies": {"kid": new}}}
        with Registry(serve) as server:
            for old in (None, "1.0.0", "2.0.0"):
                if old:
                    tree["node_modules/bar/node_modules/kid"] = {"name": "kid", "version": old}
                label = f"nested-version-{i}-{old}"
                case = install(cmd + " --maxsockets=1 --no-fund --install-strategy=" + layout, files(tree))
                a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env,
                            shared_registry=server)
                if a[0] or b[0]:
                    raise AssertionError((label, a[:3], b[:3]))
                if not old:
                    clean = a
                if layout == "hoisted" and old == "2.0.0" and new == "1.0.0":
                    repaired_install(npm, label, cmd, a, b, clean)
                    repaired += 1
                else:
                    compare_results(label, a, b)
                    matched += 1
    if (matched, repaired) != (44, 4):
        raise AssertionError((matched, repaired))
    print(f"Nested version: {matched} installs match, {repaired} incorrect upstream versions checked separately.")
