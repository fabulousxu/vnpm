"""Arborist graph relations and non-mutating placement decisions."""

from itertools import product
import json
import subprocess

from check_data import check_values, json_equal
from check_graph import flag_layouts, NODE_ORACLE, RENDER
from reference import REVISION, SOURCE


RELATIONS = """
  const gather = require('./workspaces/arborist/lib/gather-dep-set.js')
  const peers = require('./workspaces/arborist/lib/peer-entry-sets.js')
  const deepest = require('./workspaces/arborist/lib/deepest-nesting-target.js')
  const locations = set => [...set].map(n => n.location).sort()
  const render = root => [...root.inventory.values()].map(n => [
    n.location, ['a','b','p','x','@s/c'].map(name => deepest(n,name)?.location),
    [e => true, e => e.valid, e => e.valid && e.to !== n].map(f => locations(gather([n], f))),
    Object.fromEntries([...peers(n)].map(([e, group]) => [e.from.location + '|' + e.name, locations(group)])),
    [[false,false],[true,false],[false,true],[true,true]].map(args => n.canDedupe(...args)),
    [...root.inventory.values()].map(m => [m.location, !!n.matches(m), n.canReplace(m)])
  ])
  const withFlags = false
""" + NODE_ORACLE.removeprefix(RENDER)


def relations():
    yield from flag_layouts()
    for v, w, requested, peer, bundled in product(
            ["1.0.0", "2.0.0", "1.3.0"], ["1.0.0", "1.3.0", "1.5.0"], ["*", "^1", "1.0.0"],
            ["dependencies", "peerDependencies"], [False, True]):
        yield {"nodes": {
            "": {"name": "app", "dependencies": {"x": "*", "b": "*"}},
            "node_modules/x": {"name": "x", "version": "1.0.0", peer: {"b": requested},
                               "bundleDependencies": ["b"] if bundled else []},
            "node_modules/b": {"name": "b", "version": v},
            "node_modules/x/node_modules/b": {"name": "b", "version": w},
        }}


def check_relations(npm, env, binary):
    check_values(npm, env, binary, "relations", list(map(json.dumps, relations())), RELATIONS)


def pinned(test):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", SOURCE, "show",
                                    f"{REVISION}:workspaces/arborist/test/{test}.js"], text=True)


def definitions(test, start, end):
    script = pinned(test)
    first = script.index(start)
    return script[first:script.index(end, first)]


def collect(npm, env, script):
    js = SETUP + script + "\nconsole.log(JSON.stringify(results))"
    return json.loads(subprocess.check_output(["node", "--no-global-search-paths", "-"], cwd=npm, env=env,
                                              input=js.encode(), timeout=45))


SETUP = """
  process.env.ARBORIST_DEBUG = '1'
  const assert = require('node:assert/strict')
  const path = '/some/path'
  const Node = require('./workspaces/arborist/lib/node.js')
  const Link = require('./workspaces/arborist/lib/link.js')
  const CanPlaceDep = require('./workspaces/arborist/lib/can-place-dep.js')
  const {OK, KEEP, REPLACE, CONFLICT} = CanPlaceDep
  const results = []
  const inventory = root => {
    const nodes = {}, links = {}
    for (const [loc,n] of root.inventory) {
      if (n.isLink) links[loc] = n.target.location
      else nodes[loc] = {...n.package, ...(n.resolved ? {resolved:n.resolved} : {}),
                        ...(n.integrity ? {integrity:n.integrity} : {})}
    }
    return {nodes, links}
  }
  const encode = p => [p.dep.name, p.dep.version, p.edge.from.location, p.edge.type, p.edge.name,
    p.edge.spec, p.target.location, p.canPlace.description, p.canPlaceSelf.description]
  const scenario = (tree, vr, options, desc) => {
    const {dep, target, edge, preferDedupe, explicitRequest, auditReport} = options
    const nodes = [...tree.inventory.values(), ...vr.inventory.values()]
    const vulnerable = auditReport ? nodes.filter(n => auditReport.isVulnerable(n)).map(n => n.name+'@'+n.version) : []
    return {tree:inventory(tree), proposed:inventory(vr), dep:dep.location,
      targetLoc:target?.location, nodeLoc:edge.from.location, preferDedupe, explicitRequest, vulnerable,
      failed:[...vr.inventory.values()].filter(n => n.errors.length).map(n => n.location), desc}
  }
"""


def trials(npm, env):
    # Evaluate only the pinned declarative constructors in the temporary
    # export. Run the original TAP suite independently through upstream.py.
    body = definitions("can-place-dep", "  runTest('basic placement", "\n  t.end()\n})")
    script = """
      const runTest = (desc, {tree, targetLoc, nodeLoc, dep, expect, expectSelf,
          preferDedupe, peerSet, explicitRequest, auditReport}) => {
        const target = tree.inventory.get(targetLoc)
        const node = tree.inventory.get(nodeLoc)
        const edge = node.edgesOut.get(dep.name)
        if (!dep.satisfies(edge)) edge.peerConflicted = true
        const vr = new Node({sourceReference:node, path:node.path, pkg:{...node.package}, children:peerSet})
        dep.parent = vr
        for (const child of vr.children.values()) {
          for (const e of child.edgesIn) if (e.invalid) e.peerConflicted = true
        }
        const opts = {target, edge, dep, preferDedupe, explicitRequest, auditReport}
        const input = scenario(tree, vr, opts, desc)
        const c = new CanPlaceDep(opts)
        assert.equal(c.canPlace, expect, desc)
        if (expectSelf) assert.equal(c.canPlaceSelf, expectSelf, desc)
        assert.equal(c.description, c.canPlace.description || c.canPlace)
        results.push([input, [encode(c), c.allChildren.map(encode), c.conflictChildren.map(encode)]])
      }
    """ + body
    samples = collect(npm, env, script)
    if len(samples) != 50:
        raise AssertionError("expected all 50 test/can-place-dep.js inputs")
    return samples


def probe(npm, env, binary, mode, samples):
    inputs = json.dumps([json.dumps(d) for d, _ in samples]).encode()
    actual = json.loads(subprocess.check_output([binary, mode], cwd=npm, env=env, input=inputs, timeout=60))
    for (d, expected), got in zip(samples, actual, strict=True):
        if not json_equal(expected, got):
            raise AssertionError((mode, d, expected, got))
    print(f"{mode}: {len(samples)} Arborist scenarios match.")


def check_placement(npm, env, binary):
    check_relations(npm, env, binary)
    probe(npm, env, binary, "placement", trials(npm, env))
    probe(npm, env, binary, "placement", synthetic(npm, env))


def synthetic(npm, env):
    script = """
      for (const rootSpec of ['*','1','2',null])
      for (const installed of ['1.0.0','2.0.0',null])
      for (const peerVersion of ['1.0.0','2.0.0',null])
      for (const request of ['*','^1','^2'])
      for (const version of ['1.0.0','1.1.0','2.0.0'])
      for (const preferDedupe of [true,false])
      for (const explicitRequest of [true,false])
      for (const nested of [true,false]) {
        const pkg = {name:'root', dependencies:{parent:'*', b:'^1', ...(rootSpec ? {a:rootSpec} : {})}}
        const children = [{pkg:{name:'parent',version:'1.0.0', dependencies:{a:request}}}]
        if (installed) children.push({pkg:{name:'a',version:installed,peerDependencies:{b:'^1'}}})
        if (peerVersion) children.push({pkg:{name:'b',version:peerVersion}})
        const tree = new Node({path, pkg, children})
        const node = tree.children.get('parent')
        const edge = node.edgesOut.get('a')
        const target = nested ? node : tree
        const vr = new Node({path:node.path, pkg:{...node.package}, sourceReference:node})
        const dep = new Node({parent:vr, pkg:{name:'a', version, peerDependencies:{b:'^2'}}})
        new Node({parent:vr,pkg:{name:'b',version:'2.0.0'}})
        if (!dep.satisfies(edge)) edge.peerConflicted = true
        const options = {target, edge, dep, preferDedupe, explicitRequest}
        const c = new CanPlaceDep(options)
        const desc = [rootSpec,installed,peerVersion,request,version,preferDedupe,explicitRequest,nested].join('|')
        results.push([scenario(tree,vr,options,desc),[encode(c),c.allChildren.map(encode),c.conflictChildren.map(encode)]])
      }
    """
    samples = collect(npm, env, script)
    if len(samples) != 2592:
        raise AssertionError("incomplete placement matrix")
    return samples
