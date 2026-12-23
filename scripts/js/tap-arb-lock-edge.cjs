'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const Shrink = require('../vnpm-adapter/workspaces/arborist/lib/shrinkwrap.js')

t.test('hydrate only compatible entries, relativize paths, preserve live keys', t => {
  const s = new Shrink()
  s.reset()
  const path = resolve(s.path, 'node_modules/x')
  const node = { name: 'x', path, package: {}, resolved: null, integrity: null, version: '1.0.0' }
  const edge = { to: node, spec: '^1', valid: true }
  s.addEdge(edge)
  t.equal(node.resolved, null)
  s.yarnLock = { entries: new Map() }
  s.addEdge(edge)
  t.equal(node.integrity, null)
  const resolved = 'https://registry.yarnpkg.com/x/-/x-1.0.0.tgz'
  const row = { version: '2.0.0', resolved, integrity: 'value' }
  s.yarnLock.entries.set('x@^1', row)
  s.addEdge(edge)
  t.equal(node.resolved, null)
  row.version = node.version
  node.integrity = 'unrelated'
  s.addEdge(edge)
  t.equal(node.resolved, null)
  node.integrity = null
  node.resolved = 'https://example.test/x'
  s.addEdge(edge)
  t.equal(node.integrity, null)
  node.resolved = null
  s.addEdge(edge)
  t.equal(row.resolved, 'https://registry.npmjs.org/x/-/x-1.0.0.tgz')
  t.equal(node.resolved, row.resolved)
  t.equal(node.integrity, row.integrity)
  t.equal(s.get(path).integrity, 'value')
  node.resolved = 'file:' + resolve(s.path, 'local')
  node.integrity = null
  row.resolved = 'file:local'
  s.addEdge(edge)
  t.equal(node.integrity, 'value')
  node.resolved = null
  row.resolved = null
  s.addEdge(edge)
  t.equal(node.resolved, null)
  t.equal(node.integrity, 'value')
  node.integrity = null
  row.integrity = null
  s.addEdge(edge)
  t.equal(node.integrity, null)
  t.end()
})
