'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const Shrink = require('../vnpm-adapter/workspaces/arborist/lib/shrinkwrap.js')

t.test('projected and internal lock tables coexist', t => {
  const s = new Shrink()
  t.throws(() => s.toJSON(), /run load/)
  s.reset()
  s.add({ path: resolve('node_modules/x'), package: { version: '1.0.0' } })
  const data = s.toJSON()
  t.equal(data.lockfileVersion, 3)
  t.notOk(Object.hasOwn(data, 'dependencies'))
  t.ok(Object.hasOwn(s.data, 'dependencies'))
  t.equal(data.packages, s.data.packages)
  t.equal(data.packages['node_modules/x'].version, '1.0.0')
  t.equal(s.toString({ format: false }), JSON.stringify(data))
  t.match(s.toString(), /\n$/)
  t.end()
})

t.test('metadata inventory filtering, hidden tree, patch and extension upgrades', t => {
  const tree = { edgesIn: new Set(), edgesOut: new Map(), children: new Map(), package: {}, name: 'r' }
  tree.root = tree.target = tree
  tree.inventory = new Map([['', tree]])
  const add = (location, fields) => {
    const node = { location, path: resolve(location), package: { version: '1' }, ...fields }
    tree.inventory.set(location, node)
    return node
  }
  add('root', { isRoot: true })
  add('empty', { location: '' })
  add('unlisted', { extraneous: true })
  add('out', { extraneous: true, fsParent: { isRoot: true } })
  add('ok', { extraneous: true, fsParent: { isRoot: false } })
  add('node_modules/x', { extraneous: true })
  add('inert', { inert: true, package: {} })
  const kept = add('kept', { inert: true })
  const s = new Shrink({ lockfileVersion: 2 })
  s.reset()
  s.tree = tree
  s.yarnLock = { fromTree: value => t.equal(value, tree) }
  const first = s.commit()
  t.equal(first.name, 'r')
  t.strictSame(Object.keys(first.packages), ['ok', 'node_modules/x', 'kept'])
  s.npmExtensionHash = 'one'
  t.equal(s.commit().lockfileVersion, 4)
  t.equal(s.commit().packages[''].npmExtensionHash, 'one')
  s.packageExtensionsHash = 'two'
  s.lockfileVersion = 1
  t.equal(s.commit().packages[''].packageExtensionsHash, 'two')
  s.npmExtensionHash = s.packageExtensionsHash = null
  for (const flag of ['patched', 'npmExtensionApplied', 'packageExtensionsApplied']) {
    s.lockfileVersion = 3
    kept[flag] = true
    t.equal(s.commit().lockfileVersion, 4)
    delete kept[flag]
  }
  const hidden = new Shrink({ hiddenLockfile: true })
  hidden.reset()
  hidden.tree = tree
  hidden.packageExtensionsHash = 'hidden'
  const row = hidden.commit()
  t.equal(row.lockfileVersion, 3)
  t.notOk(Object.hasOwn(row.packages, ''))
  t.notOk(Object.hasOwn(hidden.data, 'dependencies'))
  t.end()
})
