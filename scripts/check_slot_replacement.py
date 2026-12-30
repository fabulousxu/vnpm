"""node.js replace/_changePath and build-ideal-tree.js processing of queued children."""

from itertools import product

from check_data import json_equal
from check_ideal import collect, example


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
