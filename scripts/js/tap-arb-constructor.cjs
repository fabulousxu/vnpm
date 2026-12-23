'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist/lib/index.js')

t.test('constructor defaults, normalized roots, shared inputs and errors', t => {
  const arb = new Arborist()
  t.equal(arb.options.Arborist, Arborist)
  t.equal(arb.registry, 'https://registry.npmjs.org/')
  t.equal(arb.path, resolve('.'))
  t.equal(arb.options.lockfileVersion, null)
  t.equal(arb.options.installStrategy, 'hoisted')
  t.equal(arb[Symbol.for('realpathCache')].get(process.cwd()), process.cwd())
  const copy = arb.explicitRequests
  copy.add('x')
  t.equal(arb.explicitRequests.size, 0)
  const config = { registry: 'https://example.test///', packumentCache: new Map(), replaceRegistryHost: 'other',
    dryRun: true, legacyPeerDeps: true, path: '/p', saveType: 'prod', binLinks: false, installLinks: true,
    workspaces: [], savePrefix: '', lockfileVersion: 2, packageLock: false, formatPackageLock: true,
    allowScripts: {}, idealTree: {}, follow: true, cache: '/a', installStrategy: 'linked', rebuildBundle: false }
  class Custom extends Arborist {}
  const local = new Custom(config)
  t.equal(config.registry, 'https://example.test/')
  t.equal(local.options.packumentCache, config.packumentCache)
  t.equal(local.idealTree, config.idealTree)
  t.equal(local.options.Arborist, Custom)
  t.equal(local.options.replaceRegistryHost, 'other')
  t.equal(local.options.installStrategy, 'linked')
  t.equal(local.options.savePrefix, '')
  t.equal(local.options.usePackageLock, false)
  const global = new Arborist({ ...config, global: true, replaceRegistryHost: 'npmjs' })
  t.equal(global.options.installStrategy, 'shallow')
  t.equal(global.replaceRegistryHost, 'registry.npmjs.org')
  t.equal(new Arborist({ registry: new String('local///') }).registry, 'local/')
  t.throws(() => new Arborist({ registry: 42 }), { name: 'TypeError' })
  t.throws(() => new Arborist({ workspaces: ['a'], global: true }), /Cannot operate on workspaces in global mode/)
  t.throws(() => new Arborist({ lockfileVersion: 4 }), { message: 'Invalid lockfileVersion config: 4' })
  t.throws(() => new Arborist({ saveType: 'unknown' }), { message: 'Invalid saveType unknown' })
  t.end()
})

t.test('subclasses inherit the async installation and ideal tree methods at their declaring layers', async t => {
  const chain = [Arborist]
  for (let i = 1; i <= 7; ++i) {
    chain.push(Object.getPrototypeOf(chain.at(-1)))
  }
  t.strictSame(chain.map(ctor => ctor.name), ['Arborist', 'IsolatedReifier', 'Reifier', 'Builder',
    'VirtualLoader', 'ActualLoader', 'IdealTreeBuilder', 'Tracker'])
  for (const [level, keys] of [
    [2, ['reify', Symbol.for('saveIdealTree'), Symbol.for('removeTrash'), Symbol.for('rollbackCreateSparseTree')]],
    [6, ['prune', 'buildIdealTree']],
  ]) {
    for (const key of keys) {
      const method = Arborist.prototype[key]
      t.equal(Object.getOwnPropertyDescriptor(chain[level].prototype, key).value, method)
      t.equal(method.constructor.name, 'AsyncFunction')
      const promise = method.call(null)
      t.type(promise, Promise)
      await t.rejects(promise, TypeError)
    }
  }
  const a = new chain[2]({})
  const b = new chain[6]({})
  t.type(a[Symbol.for('trashList')], Set)
  t.type(a[Symbol.for('bundledPayloadPaths')], Set)
  t.equal(b[Symbol.for('trashList')], undefined)
  t.equal(b[Symbol.for('bundledPayloadPaths')], undefined)
  t.not(a.explicitRequests, b.explicitRequests)
})
