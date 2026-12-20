"""Tree to raw lock files. Follow Arborist test/shrinkwrap.js 'construct metadata
from node and package data', 'skip inert nodes in commit', 'omitLockfileRegistryResolved'
and test/yarn-lock.js 'omits empty dependency list on toString output'."""

from itertools import product
import json

from check_data import check_values
from check_install_diff import cases as diff_cases, node, tree


def graphs():
    seen = set()
    for d in diff_cases():
        value = {"ideal": d["ideal"], "inert": d.get("inert", [])}
        key = json.dumps(value)
        if key not in seen:
            seen.add(key)
            yield value
    yield {"ideal": {"nodes": {"": {}}}}
    yield dict(ideal=tree({"optionalDependencies": {"gone": "^1", "kept": "*"}},
                          {"node_modules/gone": {"name": "gone"},
                           "node_modules/kept": node("kept")}),
               inert=["node_modules/gone", "node_modules/kept"])
    yield dict(ideal=tree(nodes={"old": node("old"), "old/child": node("child"),
                                  "node_modules/unrelated": node("unrelated")}))
    for spec, name, resolved in [
            ("npm:q@1", "q", "https://registry.invalid/q.tgz"),
            ("1.x", "p", "https://registry.npmjs.org/p/-/p-1.0.0.tgz"),
            ("file:../dep.tgz", "p", "file:../../../dep.tgz"),
            ("https://example.invalid/p.tgz", "p", "https://example.invalid/p.tgz"),
            ("git+https://git.example.invalid/p.git", "p", "git+https://git.example.invalid/p.git#123"),
            ("file:deps/dir", "p", "file:../../deps/dir")]:
        pkg = node(name, resolved=resolved, integrity="sha512-YQ==", funding={"url": "https://example.invalid"},
                   bin={"p": "bin.js"}, peerDependencies={"q": "*"}, deprecated="moved",
                   scripts={"install": "do-not-run"}, optionalDependencies={"child": "file:../x"},
                   license={"type": "ISC"}, engines={"node": ">=20"}, os=["linux"], cpu=["x64"])
        yield dict(ideal=tree(node("app", dependencies={"p": spec}), {"node_modules/p": pkg}))
    for v, integrity, resolv, other in product(
            ["1.0.0", "1.1.0"], [None,"sha512-YQ==","sha512-Yg=="],
            [None,"https://example.invalid/same","https://example.invalid/other"], ["*","1.0","^1"]):
        pkg = node("x", v, dependencies={"s": "1"})
        if integrity:
            pkg["integrity"] = integrity
        if resolv:
            pkg["resolved"] = resolv
        yield dict(ideal=tree(node("app", dependencies={"x": "1", "y": "*"}),
                   {"node_modules/x": node("x", resolved="https://example.invalid/same", integrity="sha512-YQ=="),
                    "node_modules/y": node("y", dependencies={"x": "1", "z": "*"}),
                    "node_modules/y/node_modules/x": pkg,
                    "node_modules/y/node_modules/z": node("z", dependencies={"x": other})}))
    for source in ["ext", "module"]:
        yield {"ideal": tree(node("app"), {"node_modules/d": node("d")}), source: "sha512-ZA=="}
    yield dict(ideal=tree(node("app", dependencies={"a": "file:./deps/a"}),
                          {"deps/a": node("a", dependencies={"root": "file:../.."})},
                          links={"node_modules/a": "deps/a", "deps/a/node_modules/root": ""}))


def cases():
    for d, (version, hidden), omit in product(
            graphs(), [(v, False) for v in range(1, 5)] + [(2, True)], [False, True]):
        yield dict(d, version=version, hidden=hidden, omitResolved=omit)


def check_lock_tree(npm, env, binary):
    check_values(npm, env, binary, "lockTree", [json.dumps(d) for d in cases()], """
const {Node,Link} = require('@npmcli/arborist')
const calcDepFlags = require('./workspaces/arborist/lib/calc-dep-flags.js')
const Shrinkwrap = require('./workspaces/arborist/lib/shrinkwrap.js')
const YarnLock = require('./workspaces/arborist/lib/yarn-lock.js')
console.log(JSON.stringify(inputs.map(text => {
  const d = JSON.parse(text)
  const {nodes, links, ws} = d.ideal
  const root = new Node({path:'/p',pkg:nodes['']})
  if (ws) root.workspaces = new Map(Object.entries(ws))
  for (const [loc,pkg] of Object.entries(nodes)) {
    if (!loc) continue
    const n = new Node({root,path:'/p/'+loc,pkg,integrity:pkg.integrity,resolved:pkg.resolved})
    if (pkg.patched) n.patched = pkg.patched
    if (d.inert?.includes(loc)) n.inert = true
  }
  for (const [loc,dest] of Object.entries(links || {})) {
    const target = root.inventory.get(dest)
    new Link({path:'/p/'+loc, target, pkg:target.package})
  }
  calcDepFlags(root)
  const meta = new Shrinkwrap({path:'/p',lockfileVersion:d.version,hiddenLockfile:d.hidden,
    resolveOptions:{omitLockfileRegistryResolved:d.omitResolved}})
  meta.reset()
  meta.tree = root
  if (d.ext) meta.packageExtensionsHash=d.ext
  if (d.module) meta.npmExtensionHash=d.module
  return [meta.toString(), YarnLock.fromTree(root).toString()]
})))
""")
