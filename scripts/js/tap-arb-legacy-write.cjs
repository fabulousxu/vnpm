'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const legacy = require('../vnpm-adapter/workspaces/arb-legacy-write.cjs')

const make = (name, extra) => {
  const node = {
    name, packageName: name, package: {}, version: '1.0.0', realpath: resolve(name),
    edgesIn: new Set(), edgesOut: new Map(), children: new Map(), ...extra,
  }
  node.target = node
  return node
}

t.test('lock aliases, source choice, legacy flags, requires and cycles', t => {
  const tree = make('r', { isRoot: true, packageName: '' })
  const state = { path: resolve('.'), tree, resolveOptions: {} }
  const link = make('link', { isLink: true })
  const x = make('x', { packageName: 'alias', peer: true, devOptional: true,
    inDepBundle: true, integrity: 'one', resolved: 'https://example.test/x.tgz' })
  for (const location of ['node_modules/p', 'a', 'b']) {
    x.edgesIn.add({ valid: true, from: { location, realpath: resolve(location) }, spec: '*' })
  }
  tree.edgesOut.set('x', { spec: '^1' })
  tree.children.set('x', x)
  tree.children.set('link', link)
  tree.children.set('y', make('y', { extraneous: true }))
  tree.children.set('z', make('z', { package: null, version: null }))
  tree.children.set('a', make('a', { resolved: 'file:../a.tgz' }))
  tree.children.set('g', make('g', { resolved: 'github:example/other' }))
  tree.children.set('h', make('', { resolved: 'github:example/other',
    edgesIn: new Set([{ from: { location: '', realpath: state.path }, spec: '', valid: true }]) }))
  x.edgesOut = new Map([['a', { spec: 'file:./here' }], ['b', { spec: '1' }], ['c', { peer: true }]])
  link.children.set('root', tree)
  const lock = legacy(state, tree, {})
  t.equal(lock.name, 'r')
  t.equal(lock.requires, true)
  const deps = lock.dependencies
  t.equal(deps.x.version, 'npm:alias@1.0.0')
  t.equal(deps.x.resolved, x.resolved)
  t.equal(deps.x.devOptional, true)
  t.equal(deps.x.peer, true)
  t.equal(deps.x.bundled, true)
  t.equal(deps.x.integrity, 'one')
  t.strictSame(deps.x.requires, { a: 'file:here', b: '1' })
  t.strictSame(deps.link, { version: 'file:link' })
  t.equal(deps.y.extraneous, true)
  t.strictSame(deps.z, {})
  t.equal(deps.a.version, 'file:../a.tgz')
  t.ok(deps.g.from)
  t.notOk(Object.hasOwn(deps.h, 'from'))
  tree.version = null
  tree.children.clear()
  t.notOk(Object.hasOwn(legacy(state, tree, { dependencies: {} }), 'dependencies'))
  t.end()
})
