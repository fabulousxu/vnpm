"""Exercise Arborist's root packageExtensions rules, descriptions, provenance and hash."""

from itertools import product
import json

from check_data import check_values


def cases():
    pkgs = [{"name": name, "version": v, **extras}
            for name, v, extras in product(
                ["a", "@x/y", "other"],
                ["1.0.0", "v1.0.1", "1.2.3-alpha.1", "2.0.0", "not-semver"],
                [{}, {"dependencies": {"b": "0"}}, {"optionalDependencies": {"b": "0"}},
                 {"peerDependencies": {"p": "0"}, "peerDependenciesMeta": {"p": {"note": True}}}])]
    pkgs += [{}, {"name": "a"}, {"name": "a", "version": "1.0.0", "dependencies": {}}]
    yield {"pkgs": pkgs}
    for bad in [None, False, True, "a", 1, [], [{}]]:
        yield {"rules": bad, "pkgs": pkgs}
    for key in ["", "@", "a@", "a@ ", "a@next", "a@npm:x", "a@git+https://example.invalid",
                "@a/x@file:x", ".a@1", "a/b", "node_modules", "a b", "-bad", "a@^1@2", "_foo"]:
        yield {"rules": {key: {}}, "pkgs": pkgs}
    for invalid in [None, False, "foo", [], {"bin": {}}, {"scripts": {}}, {"name": "x"}, {"x": 1}]:
        yield {"rules": {"a": invalid}, "pkgs": pkgs}
    for field, val in product(["dependencies", "optionalDependencies", "peerDependencies", "peerDependenciesMeta"],
                              [None, 0, [], False, {"p": None}, {"p": False}, {"p": "-"}, {"p": "2"}]):
        yield {"rules": {"a": {field: val}}, "pkgs": pkgs}
    for key, ext in product(
            ["a", "@x/y", "@x/y@1", "a@1", "a@^1", "a@~1.1", "a@*", "a@1 - 2", "a@>=1.2.3-alpha.0",
             "a@1.x || >=3", "a@v1.0.0", "a@<=2", "a@2.0.0"],
            [{}, {"dependencies": {"b": "^2", "c": "*"}}, {"optionalDependencies": {"b": ">=2"}},
             {"peerDependencies": {"p": "^1"}}, {"peerDependenciesMeta": {"p": {"optional": True}}},
             {"peerDependencies": {"p": "2"}, "peerDependenciesMeta": {"p": {"optional": False, "x": 2}}},
             {"peerDependenciesMeta": {}, "peerDependencies": {}, "optionalDependencies": {}},
             {"dependencies": {"b": "3"}, "optionalDependencies": {"b": "2"}},
             {"dependencies": {"constructor": "1"}}, {"dependencies": {"a": "2", "10": "2", "2": "1"}}]):
        yield {"rules": {key: ext}, "pkgs": pkgs}
    for obj in [{}, {"a": {}, "a@1": {}}, {"a@>=1": {}, "a@2": {}, "a@*": {}},
                {"a": {"peerDependencies": {"p": "*"}, "peerDependenciesMeta": {
                    "p": {"optional": True, "nested": {"10": 1, "2": 2, "😃": 0, "\ue000": 2, "line": ["\n"]}}}}}]:
        yield {"rules": obj, "pkgs": pkgs}


ORACLE = """
const {PackageExtensions,canonicalStringify} = require('./workspaces/arborist/lib/package-extensions.js')
const check = d => {
  const before = JSON.stringify(d)
  try {
    const rules = new PackageExtensions(d.rules)
    const selectors = rules.selectors.map(r => [r.key,r.name,r.range])
    const outcomes = d.pkgs.map(p => {
      const hit = rules.wouldMatch(p.name,p.version)
      try {
        const out = rules.apply(p)
        return [hit,[JSON.stringify(out?.pkg || p), JSON.stringify(out?.applied)]]
      } catch(e) {
        if (!e.code) throw e
        return [hit,[e.code,e.message]]
      }
    })
    return [canonicalStringify(d.rules),rules.hash,selectors,outcomes]
  } catch (e) {
    if (!e.code) throw e
    return [e.code,e.message]
  } finally {
    if (JSON.stringify(d) !== before) throw new Error('input mutated')
  }
}
console.log(JSON.stringify(inputs.map(s => check(JSON.parse(s)))))
"""


def check_extensions(npm, env, binary):
    check_values(npm, env, binary, "extensions", list(map(json.dumps, cases())), ORACLE)

def tree_cases():
    from check_solve import example
    from hashlib import sha512
    from base64 import b64encode
    rules = [
        {"a": {"dependencies": {"c": "1"}}},
        {"a@1": {"peerDependencies": {"b": "2"}}},
        {"a": {"optionalDependencies": {"bad": "*"}}},
        {"a": {"dependencies": {"b": "1"}}},
        {"a": {"peerDependenciesMeta": {"c": {"optional": True}}}},
        {"a": {}, "a@*": {}},
        {"a@1": {"scripts": {"install": "never executed"}}},
        {"c": {"peerDependencies": {"b": "2"}}},
        {"a@*": {"peerDependencies": {"opt": "*"}, "peerDependenciesMeta": {"opt": {"optional": True}}}},
        {"b": {"optionalDependencies": {"bad": "*"}}},
        {"a@next": {}}, None, [], False, {},
    ]

    def project(deps, ext, **kw):
        d = example(deps, unique=True, extensions=True, **kw)
        d["pkg"]["packageExtensions"] = ext
        return d

    for deps, ext in product([{"a": "1"}, {"alias": "npm:a@1"}, {"c": "1"}], rules):
        yield project(deps, ext)
    for member, ext in product([{}, {"packageExtensions": {"b": {}}}], [{}, {"x": {}}, {"x@^2": {}}]):
        nodes = {"packages/x": {"name": "x", "version": "1.0.0", **member}}
        d = project({}, ext, nodes=nodes)
        d["pkg"]["workspaces"] = ["packages/*"]
        yield d
    ext = {"b": {"dependencies": {"opt": "1"}}}
    raw = json.dumps(ext, sort_keys=True, separators=(",", ":")).encode()
    digest = "sha512-" + b64encode(sha512(raw).digest()).decode()
    for locked, current in product([None, digest, "sha512-stale"], [None, {}, ext, {"a": {}}]):
        root = {"name": "app", "version": "1.0.0", "dependencies": {"b": "1"}}
        b = {"version": "1.0.0"}
        if locked:
            root["packageExtensionsHash"] = locked
            b.update(dependencies={"opt": "1"}, packageExtensionsApplied={"selector": "b", "dependencies": ["opt"]})
        lock = {"lockfileVersion": 4, "packages": {"": root, "node_modules/b": b}}
        d = project({"b": "1"}, current, lock=lock)
        if current is None:
            del d["pkg"]["packageExtensions"]
        yield d
