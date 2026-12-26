"""OverrideSet selection, semantic conflicts and propagation on real Nodes."""

from itertools import product
import json

from check_data import check_values
from check_graph import NODE_ORACLE, RENDER


RULES = """
  const OverrideSet = require('./workspaces/arborist/lib/override-set.js')
  const path = rule => rule && [...rule.ancestry()].filter(r => !r.isRoot).map(r => r.key)
  const show = r => [path(r),r.name,r.keySpec,r.value]
  console.log(JSON.stringify(inputs.map(text => {
    const {overrides,name,spec,version,request} = JSON.parse(text)
    try {
      const root = new OverrideSet({overrides})
      const walk = r => [r,...[...r.children.values()].flatMap(walk)]
      const all = walk(root)
      const edge = request ?? {name,spec,rawSpec:spec}, node = {name,version}
      return all.map(r => [path(r), [...r.ruleset.values()].map(show),
        path(r.getEdgeRule(edge)),path(r.getMatchingRule(node)),path(r.getNodeRule(node)),
        all.map(s => [OverrideSet.haveConflictingRules(r,s), OverrideSet.doOverrideSetsConflict(r,s),
          path(OverrideSet.findSpecificOverrideSet(r,s)),path(OverrideSet.findCommonAncestor(r,s))])])
    } catch(e) {return [e.code || '',e.message]}
  })))
"""


def rules():
    for key in ["file:foo", "./local", "bad name", "@bad", "git+https://example.org/a", "@scope/hi",
                "x@file:../foo", "x@npm:y@2", "x@abc/foo", "a@^0.5", "a@next", "a@"]:
        yield dict(overrides={key: {}}, name="x", spec="*", version="1.0.0")
    for x, y in product(["1", "^1", "1.1.0", "", "$z", "file:../x", "npm:x@2", "next"],
                        ["2", "~1.2", "1.1.0", "$x", "git+https://example.org/x"]):
        yield dict(overrides={"a": {"x": x}, "b": {"x": y}, "x": "2"},
                   name="x", spec="*", version="1.0.0")
    for group, spec, version in product([
            {"x": {"x": {".": "1", "x": "2"}, "b": "3"}, "b": "4"},
            {"p": {"x@^1": "2", "d": "1.0.0"}, "x@^1": "3", "x@2": "$other"},
            {"x@^1": {"q": "1"}, "x@^2": {"q": "2"}, "x": {"q": "$q"}},
            {"p": {"d": {"x": "1", "b": "2"}}, "x": "3"},
            {"x@2.0.0": "1.0.0", "x@3.0.0": "2.0.0"},
        ], ["*", "1", "2.0.0", "next", "file:../x", "file:x.tgz", "https://example.org/x",
            "npm:other@2", "npm:other@next", "github:p/x", "github:p/x#semver:^1.0.0",
            "github:p/x#semver:^2.0.0"], ["1.1.0", "2.0.0", "3.0.0", "1.0.0-alpha.1"]):
        yield dict(overrides=group, name="x", spec=spec, version=version)
    # Preserve a supplied rawSpec independently from the effective spec.
    for fields in [{}, {"rawSpec": None}, {"rawSpec": ""}, {"rawSpec": "1"},
                   {"rawSpec": "github:o/r#semver:"}, {"rawSpec": "github:o/r#semver:^1"},
                   {"rawSpec": "git+https://example.invalid/o/r#semver:"},
                   {"rawSpec": "host.invalid:owner/repo"},
                   {"rawSpec": "host.invalid:owner/repo#semver:2"},
                   {"rawSpec": "host.invalid:owner/repo#semver:1"}]:
        yield dict(overrides={"x@1": "2", "x@4": "5", "x": "6"}, name="x", version="1.0.0",
                   request=dict(name="x", spec="4.1.0", **fields))


def check_rules(npm, env, binary):
    check_values(npm, env, binary, "overrideSet", list(map(json.dumps, rules())), RULES)


def graph_cases():
    for rule, raw, version, nested, bundle in product(
            ["^2", "1.2.0", "$ref", {"q": "1"}, {".": "^2", "q": "1.0.0"}],
            ["^1", "*", "2", "npm:x@^1", "latest"],
            ["1.0.0", "1.2.0", "2.1.0"], [True, False], [True, False]):
        pkg = {"dependencies": {"app": "*"}, "devDependencies": {"ref": "1.2.0"},
               "overrides": {"app": {"b@1.0.0": rule}, "q": "2.0.0"}}
        app = {"name": "app", "version": "1.0.0", "dependencies": {"b": raw}}
        if bundle:
            app["bundleDependencies"] = ["b"]
        base = "node_modules/app/" if nested else ""
        yield dict(loadOverrides=True, nodes={
            "": pkg, "node_modules/app": app,
            base + "node_modules/b": {"name": "b", "version": version, "dependencies": {"q": "*"}},
            "node_modules/q": {"name": "q", "version": "1.0.0"},
        })
    for left, right, leaf, reverse in product(
            ["1", "^1", "$ref", "1.2.0"], ["2", "~1.1", "$ref", "1.2.0"],
            [True, False], [True, False]):
        pkg = {"dependencies": {"a": "*", "b": "*"}, "devDependencies": {"ref": "1.2.0"},
               "overrides": {"a": {"x": left}, "b": {"x": right}}}
        nodes = {"": pkg}
        for name in (["b", "a"] if reverse else ["a", "b"]):
            nodes["node_modules/" + name] = {"name": name, "version": "1.1.0", "dependencies": {"p": "*"}}
        p = {"name": "p", "version": "1.0.0"}
        if not leaf:
            p["dependencies"] = {"x": "1"}
        nodes.update({"node_modules/p": p, "node_modules/x": {"name": "x", "version": "1.0.0"}})
        yield dict(loadOverrides=True, nodes=nodes)


def check_contexts(npm, env, binary):
    check_values(npm, env, binary, "overrides", list(map(json.dumps, graph_cases())),
                 "const withFlags = false\n" + NODE_ORACLE)


def links():
    for key, val, ws, root, direct in product(
            ["x", "x@1", "x@2", "x@^1.1", "p"], ["1.0.0", "2.0.0", "$ref"],
            [True, False], [True, False], [True, False]):
        rule = {key: val}
        app = {"name": "app", "dependencies": {"member": "file:member"},
               "devDependencies": {"ref": "1.0.0"}, "overrides": rule if root else {"member": rule}}
        member = {"name": "member", "version": "1.0.0", "dependencies": {"x": "1"} if direct else {"p": "*"}}
        nodes = {"": app, "member": member, "node_modules/x": {"name": "x", "version": "1.0.0"}}
        if not direct:
            nodes["node_modules/p"] = {"name": "p", "version": "1.0.0", "dependencies": {"x": "1"}}
        yield dict(loadOverrides=True, nodes=nodes, links={"node_modules/member": "member"},
                   ws={"member": "/p/member"} if ws else {})


PATHS = """
  const withFlags = false
  const path = r => r && [...r.ancestry()].filter(r => !r.isRoot).map(r => r.key)
  const render = tree => Object.fromEntries([...tree.inventory].map(([loc,n]) => [
    loc,[path(n.overrides),n.overridden,[...n.edgesOut.values()].map(e =>
      [e.name,path(e.overrides),e.spec,e.error])]]))
""" + NODE_ORACLE.removeprefix(RENDER)


def check_paths(npm, env, binary):
    check_values(npm, env, binary, "overridePaths", list(map(json.dumps, [*graph_cases(), *links()])), PATHS)


def check_override_sets(npm, env, binary):
    check_rules(npm, env, binary)
    check_contexts(npm, env, binary)
    check_paths(npm, env, binary)


def cli_cases():
    from check_cli import Case
    from check_ls import files
    rules = [{"a": {"b@1.0.0": "2.0.0"}}, {"a@^1": {"b@^1": "2.0.0"}},
             {"a": {"b": "$ref"}}, {"a": {"b": {".": "1.1.0", "q": "2.2.0"}}},
             {"other": {"b": "2.0.0"}}, {"a": {"b": "1.0.0"}, "b": "3.0.0"}]
    for rule, v in product(rules, ["1.0.0", "1.1.0", "2.0.0"]):
        data = files({
            "": {"name": "root", "version": "1.0.0", "overrides": rule,
                 "dependencies": {"a": "^1", "ref": "2.0.0"}},
            "node_modules/a": {"name": "a", "version": "1.0.0", "dependencies": {"b": "^1"}},
            "node_modules/ref": {"name": "ref", "version": "2.0.0"},
            "node_modules/b": {"name": "b", "version": v, "dependencies": {"q": "1"}},
            "node_modules/q": {"name": "q", "version": "1.0.0"},
        })
        for cmd in ["ls --all", "ls --all --json", "query :overridden", "query :invalid",
                    "explain b", "explain q --json"]:
            yield Case(cmd, files=data)
