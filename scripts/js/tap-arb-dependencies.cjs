'use strict'

const t = require('tap')
const { add, rm, saveTypeMap, hasSubKey } = require('../vnpm-adapter/workspaces/arborist/lib/add-rm-pkg-deps.js')

t.test('live map, missing entries, empty metadata, and field identity', t => {
  const dep = { name: 'x', rawSpec: '*' }
  const pkg = { devDependencies: { x: 'dev' }, peerDependencies: { x: 'p' },
    peerDependenciesMeta: { x: { optional: true }, y: {} } }
  const existing = pkg.devDependencies
  t.equal(add({ pkg, add: [dep] }), pkg)
  t.equal(existing, pkg.devDependencies)
  t.equal(existing.x, 'dev')
  t.equal(rm(pkg, ['x']), pkg)
  t.strictSame(pkg, { peerDependenciesMeta: { y: {} } })
  t.equal(hasSubKey(pkg, 'missing', 'x'), undefined)
  t.equal(hasSubKey(pkg, 'peerDependenciesMeta', 'x'), false)
  t.equal(hasSubKey(pkg, 'peerDependenciesMeta', 'y'), true)
  t.equal(add({ pkg, add: [dep], saveType: 'peerOptional' }), pkg)
  const first = pkg.peerDependenciesMeta.x
  add({ pkg, add: [dep], saveType: 'peerOptional' })
  t.equal(pkg.peerDependenciesMeta.x, first)
  t.equal(first.optional, true)
  add({ pkg, add: [dep], saveType: 'peer' })
  t.equal(first.optional, false)
  t.equal(add({ pkg: {}, add: [dep], saveType: 'peer' }).peerDependencies.x, '*')
  saveTypeMap.set('extra', 'extraDependencies')
  try {
    const doc = { extraDependencies: { x: 'custom' }, bundleDependencies: ['y'] }
    add({ pkg: doc, add: [dep], saveBundle: true })
    t.strictSame(doc, { extraDependencies: { x: 'custom' }, bundleDependencies: ['x', 'y'] })
    t.strictSame(rm(doc, ['x']), { bundleDependencies: ['y'] })
  } finally {
    saveTypeMap.delete('extra')
  }
  t.end()
})
