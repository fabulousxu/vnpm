'use strict'

const t = require('tap')
const { initialize, apply } = require('../vnpm-adapter/workspaces/arb-ideal-extensions.cjs')
const project = (realpath, inventory, rules, meta = { loadedFromDisk: true }) => ({
  options: {}, idealTree: { realpath, inventory, meta, target: { package: { packageExtensions: rules } } },
})

t.test('stale effective manifests, source queue and uncached probe', async t => {
  const root = t.testdir({
    '.npm-extension.cjs': 'exports.transformManifest = pkg => pkg.name === "x" ? ' +
      '{ dependencies: { a: pkg.full ? "2" : "1" } } : {}',
  })
  const keys = []
  const make = (name, flags) => {
    const from = { name }
    return {
      packageName: name, version: '1.0.0', package: { name, version: '1.0.0' },
      set parent (p) { t.equal(p, null); keys.push(name); inventory.delete(this) },
      edgesIn: [{ from }], ...flags,
    }
  }
  const x = make('x')
  const y = make('y', { npmExtensionApplied: {} })
  const z = make('z', { packageExtensionsApplied: {} })
  const member = make('x', { isWorkspace: true })
  const link = make('link', { isLink: true })
  const inventory = new Set([member, x, y, z, link, make('other')])
  const arb = project(root, inventory, {
    x: { peerDependencies: { q: '*' } }, link: { dependencies: { b: '*' } },
  })
  const state = { depsQueue: [] }
  await initialize(arb, state)
  t.strictSame(keys, ['x', 'y', 'z', 'link'])
  t.strictSame(state.depsQueue.map(n => n.name), keys)
  t.equal(state.depsQueue[0], x.edgesIn[0].from)
  t.equal(arb.idealTree.meta.npmExtensionHash, state.npmExtension.hash)
  t.equal(arb.idealTree.meta.packageExtensionsHash, state.packageExtensions.hash)
  const result = apply(state, { ...x.package, full: true })
  t.equal(result.pkg.dependencies.a, '2')
  t.equal(result.pkg.peerDependencies.q, '*')
  t.ok(result.npmExtensionApplied)
  t.ok(result.packageExtensionsApplied)
  const other = { name: 'other' }
  t.equal(apply(state, other).pkg, other)
  inventory.add(x)
  await initialize(arb, state)
  t.equal(state.depsQueue.length, 4)
})

t.test('absent, disabled, and invalid layers', async t => {
  const path = t.testdir({})
  const arb = project(path, [], undefined, { npmExtensionHash: 'locked' })
  const state = {}
  arb.options.ignoreExtension = true
  await initialize(arb, state)
  t.equal(arb.idealTree.meta.npmExtensionHash, 'locked')
  const p = { name: 'a' }
  t.equal(apply(state, p).pkg, p)
  arb.options.ignoreExtension = false
  await initialize(arb, state)
  t.equal(arb.idealTree.meta.npmExtensionHash, null)
  arb.idealTree.target.package.packageExtensions = { 'bad@': {} }
  await t.rejects(initialize(arb, state), { code: 'EEXTENSIONSELECTOR' })
})
