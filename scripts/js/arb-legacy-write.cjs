'use strict'

// workspaces/arborist/test/shrinkwrap.js. Observe the legacy projection
// inside commit() separately from the modern packages table.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const legacy = require('../../workspaces/arb-legacy-write.cjs')
const Shrink = old('@npmcli/arborist/lib/shrinkwrap.js')
const Native = require('../../workspaces/arborist/lib/shrinkwrap.js')

const root = resolve('tree')
const make = (name, path = 'node_modules/' + name) => {
  const n = { name, packageName: name, path: resolve(root, path), realpath: resolve(root, path),
    location: path, version: '1.2.3', package: { version: '1.2.3' },
    children: new Map(), edgesOut: new Map(), edgesIn: new Set() }
  n.target = n
  return n
}
const write = (C, rootNode, omit, commit) => {
  const s = new C({ path: root, lockfileVersion: 2, resolveOptions: { omitLockfileRegistryResolved: omit } })
  s.reset()
  s.tree = rootNode
  s.data.dependencies = { old: { version: '0' } }
  const result = commit(s)
  const { packages, ...projection } = result
  return [projection, s.data.dependencies === result.dependencies, result.dependencies?.x?.requires]
}
const original = (tree, omit) => write(Shrink, tree, omit, s => s.commit())
const native = (tree, omit) => write(Native, tree, omit, s => legacy(s, tree, s.data))

const fixture = (mask, request, source) => api => {
  const tree = make('root', '')
  tree.isRoot = true
  tree.root = tree
  tree.inventory = new Map()
  tree.packageName = mask & 8 ? '' : 'example'
  tree.version = mask & 1 ? null : '2.0.0'
  tree.edgesOut.set('x', { spec: '*' })
  const x = make('x')
  tree.children.set('x', x)
  x.peer = mask & 1
  x.dev = mask & 2
  x.optional = mask & 4
  x.devOptional = mask & 8
  x.extraneous = mask & 16
  x.isLink = mask & 32
  x.inDepBundle = mask & 64
  x.packageName = mask & 128 ? '@s/other' : 'x'
  x.integrity = mask & 32 ? undefined : 'test'
  x.resolved = source
  if (x.isLink) {
    x.realpath = resolve(root, 'links/x')
  }
  if (request) {
    for (const [location, spec, valid] of [['', 'invalid spec!', false], ['node_modules/y', '1', true],
      ['z', 'file:./later', true], ['a', request, true]]) {
      const from = { location, realpath: resolve(root, location) }
      x.edgesIn.add({ from, spec, valid })
    }
  }
  x.edgesOut.set('z', { spec: 'file:./deps/../z' })
  x.edgesOut.set('peer', { spec: 'file:other', peer: true })
  x.edgesOut.set('w', { spec: '^1' })
  return api(tree, mask & 256)
}

const links = mask => api => {
  const tree = make('root', '')
  tree.root = tree
  tree.inventory = new Map()
  tree.isRoot = true
  const x = make('x')
  const y = make('y')
  const z = make('z')
  if (mask & 1) {
    tree.children.set('x', x)
  }
  if (mask & 2) {
    tree.children.set('y', y)
  }
  if (mask & 4) {
    x.children.set('z', z)
  }
  if (mask & 8) {
    y.children.set('z', z)
  }
  if (mask & 16) {
    z.children.set('root', tree)
  }
  if (mask & 32) {
    y.children.set('y', y)
  }
  if (mask & 64) {
    x.children.set('y', y)
    y.children.set('x', x)
  }
  if (mask & 128) {
    y.isLink = true
    y.realpath = x.realpath
    y.target = x
  }
  if (mask & 256) {
    x.version = null
    y.package = null
    z.packageName = undefined
  }
  return api(tree, false)
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    await compare(links(mask))
    await compare(fixture(mask, '^1', 'https://example.test/x.tgz'))
  }
  for (const spec of [null, '*', 'file:../lib', 'file:../x.tgz', 'npm:y@^1', 'invalid tag',
    'github:example/demo#v1', 'https://example.test/raw.tgz']) {
    for (const source of [null, '1.2.3', 'file:../x.tgz', 'file:../lib', 'https://example.test/x.tgz',
      'github:example/demo#v1', 'not a spec']) {
      for (const mask of [0, 1, 32, 128, 256, 511]) {
        await compare(fixture(mask, spec, source))
      }
    }
  }
  for (const data of [false, [], ['rank'], ['source', null, ''], ['requires', 5, '']]) {
    const { state } = await protect(() => call('arb.legacyWrite', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-legacy-write', 'shrinkwrap', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
