"""Compare reify decisions, collapsed parents and traversal with Arborist Diff.calculate."""

from itertools import product
import json

from check_data import check_values


def node(name, v="1.0.0", **data):
    return {"name": name, "version": v, **data}


def tree(root=None, nodes=None, **kw):
    return {"nodes": {"": root or node("app"), **(nodes or {})}, **kw}


def cases():
    for x, y, change, bins in product(
            [None, "1.0.0", "1.1.0"], [None, "1.0.0", "1.1.0"], range(12), [False, True]):
        old, new = {}, {}
        if change == 1:
            old["resolved"] = "https://registry.invalid/a"
        if change == 2:
            old["resolved"] = new["resolved"] = "https://registry.invalid/a"
        if change in [3, 4, 5, 6, 7]:
            old["integrity"] = "sha1-YQ== sha512-Yg=="
            if change != 3:
                new["integrity"] = ["sha1-YQ==", "sha512-Yg==", "sha1-YQ== sha512-Yw==", "sha256-YQ=="][change-4]
        if change in [8, 9, 10]:
            old["patched"] = {"integrity": "sha1-YQ==", "path": "a"}
            if change != 8:
                new["patched"] = {"integrity": "sha1-YQ==" if change == 9 else "sha1-Yg==", "path": "b"}
        if change == 11:
            new["patchRemoved"] = True
        actual = tree(nodes={"node_modules/p": node("p",x,**old)} if x else {})
        ideal = tree(nodes={"node_modules/p": node("p",y,**new)} if y else {})
        yield dict(actual=actual, ideal=ideal, missing=["node_modules/p"] if bins and y else [])

    def nested(a, b, child, sub, dev):
        def ver(v):
            return "1.0.0" if v == 1 else "2.0.0"
        root = node("app", dependencies={"a": "*"}, optionalDependencies={"b": "*"}, devDependencies={"d": "*"})
        nodes = {}
        if a:
            nodes["node_modules/a"] = node("a",ver(a), dependencies={"c":"*"})
        if b:
            nodes["node_modules/b"] = node("b",ver(b))
        if child and a:
            nodes["node_modules/a/node_modules/c"] = node("c", ver(child),dependencies={"s":"*"})
        if sub and child and a:
            nodes["node_modules/a/node_modules/c/node_modules/s"] = node("s", ver(sub))
        if dev:
            nodes["node_modules/d"] = node("d", ver(dev))
        return tree(root, nodes)

    layouts = [(0,0,0,0,0), (1,0,1,0,1), (1,1,2,2,1), (2,1,1,2,0), (2,2,2,1,2), (1,2,0,0,1)]
    for a,b,opts in product(layouts, layouts, [
            {}, {"omit":["dev"]}, {"omit":["optional"]}, {"omit":["optional","dev"]},
            {"inert":["node_modules/a"]}, {"inert":["node_modules/a/node_modules/c"]},
            {"filter":["node_modules/a"]}, {"filter":["node_modules/b"]}]):
        actual = nested(*a)
        ideal = nested(*b)
        if any(key not in actual["nodes"] and key not in ideal["nodes"] for key in opts.get("filter", [])):
            continue
        yield dict(actual=actual, ideal=ideal, **opts)

    def workspace(s, other):
        nodes = {"pkgs/w": node("w", dependencies={"x":"*"}), "node_modules/unused": node("unused",other)}
        if s:
            nodes["pkgs/w/node_modules/x"] = node("x",s)
        return tree(node("app", workspaces=["pkgs/*"]), nodes, ws={"w":"/p/pkgs/w"}, links={"node_modules/w":"pkgs/w"})

    for x, y, selected in product([None,"1.0.0","1.2.0"], [None,"1.0.0","1.2.0"],
                                  [[], ["pkgs/w"], ["node_modules/w"]]):
        yield dict(actual=workspace(x, "1.0.0"), ideal=workspace(y,"2.0.0"), filter=selected)

    def bundled(top, inner, deps):
        root = node("app", dependencies={"p":"*"})
        nodes = {}
        if top:
            nodes["node_modules/p"] = node("p", top, bundleDependencies=["a"], dependencies={"a":"*"})
        if inner:
            nodes["node_modules/p/node_modules/a"] = node("a", inner, dependencies={"b":"*"})
        if deps:
            nodes["node_modules/p/node_modules/b"] = node("b")
        return tree(root, nodes)

    variants = [(None,None,False), ("1.0.0",None,False), ("1.0.0","1.2.0",True),
                ("2.0.0","1.2.0",False), ("1.0.0","2.0.0",False)]
    for a,b in product(variants,repeat=2):
        yield dict(actual=bundled(*a), ideal=bundled(*b))


def check_install_diff(npm, env, binary):
    check_values(npm, env, binary, "installDiff", [json.dumps(d) for d in cases()], """
const calcDepFlags = require('./workspaces/arborist/lib/calc-dep-flags.js')
const {Node,Link} = require('@npmcli/arborist')
const Diff = require('./workspaces/arborist/lib/diff.js')
const create = ({nodes, links, ws}) => {
  const root = new Node({path:'/p',pkg:nodes['']})
  if (ws) root.workspaces = new Map(Object.entries(ws))
  for (const [loc,pkg] of Object.entries(nodes)) {
    if (!loc) continue
    const n = new Node({root,path:'/p/'+loc,pkg,integrity:pkg.integrity,resolved:pkg.resolved})
    if (pkg.patched) n.patched = pkg.patched
    if (pkg.patchRemoved) n.patchRemoved = true
  }
  for (const [loc,dest] of Object.entries(links || {})) {
    const target = root.inventory.get(dest)
    new Link({path:'/p/'+loc, target, pkg:target.package})
  }
  calcDepFlags(root)
  return root
}
const loc = d => (d.actual || d.ideal).location
const edits = d => [
  ...(d.action ? [[d.action,loc(d),loc(d.parent)]] : []),
  ...d.children.flatMap(edits)
]
console.log(JSON.stringify(inputs.map(text => {
  const d = JSON.parse(text), actual = create(d.actual), ideal = create(d.ideal)
  for (const key of d.inert || []) {
    const n = ideal.inventory.get(key)
    if(n) n.inert = true
  }
  for (const key of d.missing || []) {
    const n = ideal.inventory.get(key)
    Object.defineProperty(n,'binPaths',{value:['/dev/null/nonexistent-vnpm-test-bin']})
  }
  const filterNodes = (d.filter || []).flatMap(k => [actual.inventory.get(k),ideal.inventory.get(k)].filter(Boolean))
  const diff = Diff.calculate({actual,ideal,filterNodes,omit:new Set(d.omit || [])})
  return [edits(diff),diff.unchanged.map(n=>n.location),diff.removed.map(n=>n.location),diff.leaves.map(loc)]
})))
""")


def check_install_output(npm, env, binary):
    data = []
    for i in range(27):
        old, new = {}, {}
        for j in range(i % 3):
            old["node_modules/old"+str(j)] = node("old"+str(j))
        for j in range((i // 3) % 3):
            new["node_modules/new"+str(j)] = node("new"+str(j))
        for j in range(i // 9):
            old["node_modules/shared"+str(j)] = node("shared"+str(j))
            new["node_modules/shared"+str(j)] = node("shared"+str(j), "2.0.0")
        for ms in [0, 999, 1499, 1500, 60000, 3599999, 3600000, 86400000]:
            for use_json in [False, True]:
                data.append(json.dumps(dict(actual=tree(nodes=old), ideal=tree(nodes=new), ms=ms, json=use_json)))
    for d in cases():
        if set(d) == {"actual", "ideal"}:
            for mode in [True, False]:
                data.append(json.dumps(dict(d, ms=801, json=mode)))
    check_values(npm, env, binary, "installOutput", data, """
const {Node} = require('@npmcli/arborist')
const calcDepFlags = require('./workspaces/arborist/lib/calc-dep-flags.js')
const Diff = require('./workspaces/arborist/lib/diff.js')
const reifyOutput = require('./lib/utils/reify-output.js')
const create = ({nodes}) => {
  const root = new Node({path:'/p',pkg:nodes['']})
  for(const [loc,pkg] of Object.entries(nodes)) {
    if(loc) new Node({root,path:'/p/'+loc,pkg})
  }
  calcDepFlags(root)
  return root
}
const color = s => s
const chalk = {blue:color,green:color,cyan:color}
const now = Date.now
console.log(JSON.stringify(inputs.map(raw => {
  const d = JSON.parse(raw), actual = create(d.actual), ideal = create(d.ideal)
  const diff = Diff.calculate({actual,ideal})
  const npm = {started:1000, config:{get:k=>k==='dry-run'}, flatOptions:{json:d.json}, chalk}
  let result = ''
  const listen = (kind,x) => {
    if (kind === 'standard') result += (x || '') + '\\n'
    else if(kind === 'buffer') result += JSON.stringify(x,null,2)+'\\n'
    else throw new Error('unexpected output '+kind)
  }
  try {
    Date.now = () => npm.started + d.ms
    process.on('output', listen)
    reifyOutput(npm,{diff,actualTree:ideal})
  } finally {
    process.off('output', listen)
    Date.now = now
  }
  return result
})))
""")
