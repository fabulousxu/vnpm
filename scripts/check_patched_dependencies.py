"""Arborist test/patched-dependencies.js, extended with ordered ranges and disk inputs."""

from itertools import product
import json

from check_data import check_values


def selectors():
    for name, specs, version in product(
            ["lodash", "@babel/core", "x"],
            [[None], ["4.17.21", "^4.0.0", None], ["^4.0.0", None], ["4.17.21"],
             ["7.23.0"], [">=1.0.0 <3.0.0", ">=1.5.0 <2.0.0"],
             [">=1.5.0 <2.0.0", ">=1.0.0 <3.0.0"], [">=1.0.0 <2.0.0", ">=1.5.0 <3.0.0"],
             ["*", "1", "~1.7", "v1.7.0"], ["", None, "no-tag"], ["1.x", "1"], ["^1.0.0-beta.1", None],
             ["1 || 2", "^2", "2.0.0+test"], ["<=2", ">=1", "1.7.0"]],
            ["4.17.21", "4.5.0", "3.0.0", "1.7.0", "5.0.0", "1.0.0-beta.2", "2.0.0", "7.23.0"]):
        rules = [name if spec is None else name+"@"+spec for spec in specs]
        for target in (name, "other"):
            yield dict(rules=rules, name=target, version=version)


def check_patch_selectors(npm, env, binary):
    check_values(npm, env, binary, "patchRules", list(map(json.dumps, selectors())), """
const {parseSelector, matchSelector} = require('./workspaces/arborist/lib/patched-dependencies.js')
console.log(JSON.stringify(inputs.map(raw => {
  const d = JSON.parse(raw)
  const selectors = d.rules.map(key => ({key, ...parseSelector(key)}))
  const parsed = selectors.map(s => [s.name,s.spec])
  try { return [parsed,matchSelector(selectors,d)?.key] }
  catch (e) { if (!e.code) throw e; return [parsed,[e.code,e.message]] }
})))
""")


def tree_patches():
    from check_solve import example
    content = "--- a/lib/a.js\n+++ b/lib/a.js\n@@ -1 +1 @@\n-x\n+y\n"

    def project(deps, mapping, **kw):
        d = example(deps, unique=True, patches={"fix.patch": content, "patches/file": "资料\r\n"}, **kw)
        d["pkg"]["patchedDependencies"] = mapping
        return d

    for rules, allow in product([
            {"a": "fix.patch"}, {"a@1.5.0": "fix.patch"}, {"a@^1": "patches/file"},
            {"a@~1.5.0": "fix.patch", "a": "fix.patch"}, {"a@3": "missing"}, {"unused": "fix.patch"},
            {"a@>=1 <2": "fix.patch", "a@>=1.4 <3": "fix.patch"}, {"a": "../fix.patch"},
            {"b": "./patches/../fix.patch"}, {"a": "not-found"}, {"a": "..hidden"}, {"a": "."},
            {"b": "fix.patch", "a": "fix.patch"}, {"a": "patches/file", "b@2.0.0": "fix.patch"},
            {"a": "fix.patch", "b@3": "fix.patch", "c": "fix.patch"}], [False, True]):
        yield project({"a": "1"}, rules, args=["--allow-unused-patches"] if allow else [],
                      options={"allowUnusedPatches": allow})
    for installed, select in product(["alias", "b"], ["alias", "b"]):
        yield project({installed: "npm:b@1"}, {select: "fix.patch"})
    for path in ["file:local", "file:p.tgz", "{URL}remote.tgz"]:
        yield project({"pkg": path}, {"pkg": "fix.patch"}, args=["--allow-remote=all"], options={"allowRemote": "all"},
                      nodes={"local": {"name": "pkg", "version": "1.0.0"}}, tarball={"name": "pkg", "version": "1.0.0"})
    for ext in [{"a": "fix.patch"}, {}]:
        d = project({}, {}, nodes={"packages/x": {"name": "x", "version": "1.0.0", "patchedDependencies": ext}})
        d["pkg"]["workspaces"] = ["packages/*"]
        yield d
    for rules in [{"a@1": "fix.patch"}, {"a": "fix.patch", "b": "patches/file"}, {"a": "gone"},
                  {"a": "fix.patch", "extra": "missing"}]:
        yield project({"a": "1", "b": "1"}, rules, command="uninstall", args=["a"], requests={"rm": ["a"]})
    for rules in [{}, {"b": "fix.patch"}, {"b@1": "patches/file"}]:
        info = {"version": "1.0.0", "patched": {"path": "old", "integrity": "sha512-old"}}
        lock = {"lockfileVersion": 4, "packages": {"": {}, "node_modules/b": info}}
        yield project({"b": "1"}, rules, lock=lock)
