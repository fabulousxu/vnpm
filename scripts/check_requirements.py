"""Optional failure closure and required-edge checks against Arborist."""

from itertools import product
import json

from check_data import check_values
from check_graph import NODE_ORACLE, RENDER, flag_layouts


def branches():
    yield from flag_layouts()
    for required, source, shared, cycle, sub in product(
            ["dependencies", "optionalDependencies", "devDependencies"],
            ["dependencies", "optionalDependencies", "peerDependencies"], [True, False],
            [True, False], [True, False]):
        root = {"optionalDependencies": {"a": "1"}, required: {"b": "*"}}
        if required == "optionalDependencies":
            root[required]["a"] = "1"
        yield {"nodes": {
            "": root,
            "node_modules/a": {"name": "a", "version": "1.0.0", source: {"x": "1", "p": "*"}},
            "node_modules/b": {"name": "b", "version": "1.0.0", "dependencies": {"p": "*"} if shared else {}},
            "node_modules/x": {"name": "x", "version": "1.0.0",
                               "dependencies": {"a": "1", "z": "*"} if cycle else {"z": "*"}},
            "node_modules/p": {"name": "p", "version": "1.0.0"},
            **({"node_modules/z": {"name": "z", "version": "1.0.0"}} if sub else {}),
        }}


CHECK = """
  const withFlags = true
  const optionalSet = require('./workspaces/arborist/lib/optional-set.js')
  const render = root => [...root.inventory.values()].map(n => [
    n.location, n.depth, n.top.location,
    [[],['dev'],['peer'],['optional'],['dev','optional'],['peer','dev','optional']]
      .map(omit => n.shouldOmit(new Set(omit))),
    n.optional ? [...optionalSet(n)].map(m => m.location).sort() : null,
  ])
""" + NODE_ORACLE.removeprefix(RENDER)


def check_requirements(npm, env, binary):
    check_values(npm, env, binary, "optionalSets", list(map(json.dumps, branches())), CHECK)
