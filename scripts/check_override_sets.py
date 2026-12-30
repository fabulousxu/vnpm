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


def typed_rules():
    # OverrideSet constructor, edge.js spec access and semver.intersects.
    keys = ["x@1", "x@^1", "x@>=2", "x@npm:y@^1", "x@file:foo", "x@github:o/r#semver:~1",
            "x@latest", "x@", "x", "x@1.x", "x@1 - 3"]
    values = [None, False, True, 9, [], ["a"], "", 0, {".": ""}, {".": False}, {".": True}, {".": 0},
              {".": 1}, {".": None}, {".": []}, {".": {}}, {".": "$dep"}, {"x": None}]
    for key, value in product(keys, values):
        yield dict(overrides={key: value}, name="x", spec="next", version="1.0.0")
    for key, spec in product(keys, [
            "github:p/q#semver:", "github:p/q#semver:foo%20bar", "github:p/q#semver:%3E%3D1%20abc",
            "github:p/q#semver:%3E%3D1%20%7C%7C%20broken%20tag", "x/foo#semver:2", "x/y#semver:~1.1.0",
            ">= 1", "* || latest", "../x.tgz", "a/b", "npm:@s/a@next", "1||", "2.0.0-pre.1"]):
        yield dict(overrides={key: "2"}, name="x", spec=spec, version="1.0.0")


def check_rules(npm, env, binary):
    check_values(npm, env, binary, "overrideSet", list(map(json.dumps, rules())), RULES)
    check_values(npm, env, binary, "overrideSet", list(map(json.dumps, typed_rules())), RULES)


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


def install_inputs():
    values = [None, True, False, 0, 1, {}, [], ["1"], {"x": None}, {".": True}, {".": False}, {".": 9},
              {".": 0}, {".": {}}, {".": []}, {".": ""}, {".": "*"}, {".": "1"}, {".": "2"},
              {".": "$bad"}, {".": None}, {".": "$host"}]
    tables = [{"x": v} for v in values] + [
        {"x@next": "1"}, {"x@1": "2"}, {"x@2": {".": 1}}, {"x@1.2.0 || latest": "1"}]
    for config, (name, nested) in product(tables, [("x", False), ("host", True), ("host", False)]):
        yield name, config, nested
    others = [["1"], ["2"], [None], ["$bad"], [{".": 9}], {"0": [None]}, {"x": [None]}, "xx",
              None, 0, True, {"file:foo": None}, {"x@1": {".": {"n": True}}}, {"x@next": True},
              {"@bad": None}, {"x@1.2.0 || latest": {}}, {"x@2": {".": []}}]
    for config, name in product(others, ["0", "host", "x"]):
        yield name, config, name == "host"


def check_override_install(npm, binary, isolated_env):
    from concurrent.futures import ThreadPoolExecutor
    from check_cli import worker_count
    from check_install_registry import route
    from check_ls import files
    from check_reify import install
    from check_registry_cli import pair
    from mock_registry import compare_results

    def run(item):
        i, ((name, config, nested), command) = item
        root = {"name": "app", "version": "1.0.0", "dependencies": {name: "1"}, "overrides": config}
        data = files({"": root})
        case = install(command + " --maxsockets=1 --no-fund --fetch-retries=0", data)
        responses = {}
        for package in ("x", "host", "0"):
            manifest = {"name": package, "version": "1.0.0"}
            if nested and package == "host":
                manifest["dependencies"] = {"x": "1"}
            responses[package] = route(manifest, url="{URL}" + package + "/-/" + package + "-1.0.0.tgz")

        def serve(base, method, path, headers, body):
            return responses[path.split("/")[1]](base, method, path, headers, body)

        label = f"typed-override-{i}"
        a, b = pair("install_registry", (label, (case, serve)), npm, binary, isolated_env)
        compare_results(label, a, b)
        if not b[0]:
            return "ok"
        summary = json.loads(b[1])["error"]["summary"]
        if summary not in ("this.overrides.value.startsWith is not a function", "Invalid comparator: latest"):
            return "other"
        if (b[0] != 1 or [r[:2] for r in b[4]] != ([("GET", "/host")] if nested else [])
                or "project/package-lock.json" in b[3] or "project/node_modules" in b[3]
                or b[3]["project/package.json"][2] != data["project/package.json"].encode()):
            raise AssertionError((label, summary, b[4]))
        return summary

    inputs = list(product(install_inputs(), ["install", "install --package-lock-only"]))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = list(pool.map(run, enumerate(inputs)))
    counts = [results.count(k) for k in ("ok", "other", "this.overrides.value.startsWith is not a function",
                                         "Invalid comparator: latest")]
    if counts != [172, 58, 20, 8]:
        raise AssertionError(counts)
    print(f"Override values: {len(inputs)} CLI pairs match including 86 rejections.")
