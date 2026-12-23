'use strict'

const t = require('tap')
const graph = require('../vnpm-adapter/workspaces/arb-isolated-graph.cjs')

const make = (name, extra) => {
  const item = {
    packageName: name, name, path: '/tree/' + name, location: name, package: { name, version: '1.0.0' },
    version: '1.0.0', edgesOut: new Map(), edgesIn: new Set(), fsChildren: new Set(), ...extra,
  }
  item.target = item
  return item
}
const root = () => make('root', { isProjectRoot: true, path: '/tree', location: '' })
const connect = (from, to, extra) => {
  const name = to?.name || 'missing'
  const edge = { from, to, name, valid: true, spec: '1', rawSpec: '1', ...extra }
  from.edgesOut.set(name, edge)
  to?.edgesIn.add(edge)
}
const arb = (idealTree, omit = []) => ({ idealTree, options: { omit } })

t.test('graph cycles share objects and edge groups keep their order', async t => {
  const tree = root()
  const a = make('a')
  const b = make('b')
  const c = make('c', { isWorkspace: true })
  const d = make('d', { isWorkspace: true, packageName: undefined })
  tree.fsChildren.add(c)
  tree.fsChildren.add(d)
  tree.package.devDependencies = { c: '1' }
  connect(tree, c)
  connect(tree, d)
  connect(tree, a)
  connect(tree, b, { optional: true })
  connect(a, b)
  connect(b, a)
  connect(c, a)
  connect(c, c)
  connect(tree, null)
  const state = graph.create()
  const instance = arb(tree)
  await graph.collect(instance, state)
  const view = instance.idealGraph
  const [first, local, last] = view.dependencies
  t.same(view.dependencies.map(n => n.name), ['a', 'c', 'b'])
  t.equal(view.root, view)
  t.equal(local, view.workspaces[0])
  t.equal(local.localDependencies[0], local)
  t.equal(local.externalDependencies[0], first)
  t.equal(first.dependencies[0], last)
  t.equal(last.dependencies[0], first)
  t.ok(first.isRootDependency)
  t.same([...state.declared], ['c'])
  t.equal(view.workspaces[1].name, 'd')
  await graph.collect(instance, state)
  t.not(instance.idealGraph, view)
  t.equal(instance.idealGraph.externalDependencies[0], first)
  const filtered = arb(tree, ['dev', 'optional'])
  await graph.collect(filtered, graph.create())
  t.same(filtered.idealGraph.dependencies.map(n => n.name), ['a'])
})

t.test('external file links and missing peers remain distinct from stored packages', async t => {
  const tree = root()
  const link = make('file', { isLink: true, resolved: 'file:../file' })
  const target = make('source', { packageName: 'file' })
  link.target = target
  const child = make('child')
  const peer = make('peer')
  const opt = make('opt')
  const dead = make('dead', { inert: true })
  const hidden = make('hidden', { extraneous: true })
  tree.fsChildren.add(hidden)
  tree.package.bundledDependencies = ['hidden']
  connect(tree, hidden)
  connect(tree, link)
  connect(tree, child)
  connect(child, peer)
  connect(child, opt)
  connect(child, dead)
  tree.package.peerDependencies = { peer: '1', child: '*', absent: '*' }
  tree.package.peerDependenciesMeta = {
    opt: { optional: true }, omitted: {}, dead: { optional: true }, peer: { optional: true },
  }
  tree.legacyPeerDeps = true
  tree.resolve = name => ({ peer, opt, dead })[name]
  const instance = arb(tree)
  await graph.collect(instance, graph.create())
  const view = instance.idealGraph
  t.same(view.dependencies.map(n => n.name), ['child', 'peer', 'file', 'opt'])
  t.same(view.workspaces.map(n => n.packageName), ['file'])
  t.equal(view.localDependencies[0], view.workspaces[0])
  t.notOk(view.external.some(n => n.name === 'dead'))
  t.equal(view.externalOptionalDependencies[0].isRootDependency, false)
  t.equal(view.externalOptionalDependencies[0], view.dependencies[0].dependencies[1])
  const error = new Error('edge selection failed')
  child.shouldOmit = () => { throw error }
  t.equal(await graph.collect(arb(tree), graph.create()).catch(e => e), error)
})

t.test('omit selects direct edge types without removing the same transitive dependency', async t => {
  const tree = root()
  const host = make('host')
  const tool = make('tool')
  const maybe = make('maybe')
  const shared = make('shared')
  connect(tree, host)
  connect(tree, tool, { dev: true })
  connect(tree, maybe, { optional: true, peer: true })
  connect(tree, shared, { peer: true })
  connect(host, tool, { dev: true })
  connect(host, shared, { peer: true })
  for (const [omit, expected] of [
    [['dev'], ['host', 'shared', 'maybe']],
    [['optional'], ['host', 'tool', 'shared']],
    [['peer'], ['host', 'tool']],
    [['peer', 'dev'], ['host']],
  ]) {
    const instance = arb(tree, omit)
    await graph.collect(instance, graph.create())
    const view = instance.idealGraph
    t.same(view.dependencies.map(n => n.name), expected)
    t.same(view.dependencies[0].dependencies.map(n => n.name), ['tool', 'shared'])
  }
})
