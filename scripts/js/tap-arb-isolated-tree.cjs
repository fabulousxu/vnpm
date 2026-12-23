'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const { IsolatedLink, IsolatedNode } = require('../vnpm-adapter/workspaces/arborist/lib/isolated-classes.js')

t.test('undeclared workspace links remain visible to tree filters', async t => {
  for (const declared of [true, false]) {
    const path = t.testdir({
      'package.json': JSON.stringify({
        name: 'root', workspaces: ['ws'], dependencies: declared ? { ws: '*' } : {},
      }),
      ws: { 'package.json': JSON.stringify({ name: 'ws', version: '1.1.0', bin: 'cli' }) },
    })
    const arb = new Arborist({ path, offline: true, ignoreScripts: true, installStrategy: 'linked' })
    const original = await arb.buildIdealTree()
    const root = await arb.createIsolatedTree()
    t.equal(arb.idealTree, original)
    t.type(root, IsolatedNode)
    t.equal(root.inventory.get(''), root)
    const member = root.inventory.get('ws')
    const link = root.children.get('ws')
    t.type(link, IsolatedLink)
    t.equal(link.target, member)
    t.equal(member.isOwnerWorkspace, true)
    t.equal(member.linksIn.has(link), true)
    t.equal(link.location, declared ? 'node_modules/ws' : 'ws/node_modules/ws')
    t.equal(!!link.isUndeclaredWorkspaceLink, !declared)
    t.equal(root.edgesOut.has('ws'), declared)
    if (declared) {
      t.equal(root.edgesOut.get('ws').to.target, member)
      t.same(member.binPaths, [resolve(path, 'node_modules/.bin/ws')])
    }
  }
})

const packageNode = name => {
  const n = {
    name, packageName: name, location: 'node_modules/' + name, package: { name, version: '1.0.0' },
    version: '1.0.0', edgesIn: new Set(), edgesOut: new Map(), fsChildren: new Set(), path: '/tree/node_modules/' + name,
  }
  n.target = n
  return n
}
const app = () => Object.assign(packageNode('app'), { isRoot: true, isProjectRoot: true, location: '', path: '/tree' })
const connect = (from, to, optional = false) => {
  const name = to?.name || 'missing'
  const edge = { from, to, optional, name, spec: '1', rawSpec: '1', valid: true }
  from.edgesOut.set(name, edge)
  to?.edgesIn.add(edge)
}

t.test('a bundle closure remains outside the store including repeated edges', async t => {
  const tree = app()
  const first = packageNode('first')
  const second = packageNode('second')
  tree.package.bundledDependencies = ['first']
  connect(tree, first)
  connect(first, second)
  connect(second, first)
  connect(second)
  connect(tree)
  const arb = new Arborist({ idealTree: tree, path: tree.path })
  const root = await arb.createIsolatedTree()
  const child = root.children.get(first.location)
  t.ok(child.inBundle)
  t.notOk(child.isInStore)
  t.equal(child.edgesOut.get(second.name).to, root.inventory.get(second.location))
  t.equal(root.inventory.get(second.location).edgesOut.get(first.name).to, child)
  t.equal(child.edgesIn.size, 2)
  t.equal(root.edgesOut.get(first.name).to, child)
})

t.test('store nodes link to a shared target, including optional back edges', async t => {
  const tree = app()
  const a = packageNode('a')
  const b = packageNode('b')
  a.package.bin = 'cli'
  a.optional = true
  connect(tree, a, true)
  connect(tree, b)
  connect(a, b)
  connect(b, a, true)
  const arb = new Arborist({ idealTree: tree, path: tree.path })
  const root = await arb.createIsolatedTree()
  const link = root.edgesOut.get('a').to
  const target = link.target
  t.ok(link.isStoreLink)
  t.ok(link.optional)
  t.ok(target.isInStore)
  t.equal(target.parent, root)
  t.equal(target.binPaths.length, 2)
  t.equal(target.isRootDependency, true)
  t.equal(target.edgesOut.get('b').to.target.edgesOut.get('a').to.target, target)
  t.equal(link.edgesOut.get('a').to, target)
  t.equal(root.inventory.get(target.location), target)
  t.equal(link.resolved, 'file:' + target.location.slice('node_modules/'.length))
})

t.test('a missing physical target or repeated key creates no extra edge', async t => {
  const arb = new Arborist({ idealTree: app(), path: '/tree' })
  const project = name => ({
    name, packageName: name, package: { name }, dependencies: [],
    localDependencies: [], externalDependencies: [], externalOptionalDependencies: [],
  })
  const a = project('a')
  const missing = project('missing')
  const view = Object.assign(project('app'), {
    workspaces: [], localPath: '/tree', path: '/tree', localLocation: '', isProjectRoot: true,
    external: [a, { ...a }], externalDependencies: [missing],
  })
  arb.makeIdealGraph = async () => { arb.idealGraph = view }
  const root = await arb.createIsolatedTree()
  t.equal(root.inventory.size, 2)
  t.equal(root.edgesOut.size, 0)
  t.equal(root.children.size, 1)
})
