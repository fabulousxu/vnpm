'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const entry = require('../vnpm-adapter/workspaces/arb-reify-entry.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const load = Symbol.for('loadTrees')
const diff = Symbol.for('diffTrees')
const save = Symbol.for('saveIdealTree')

const sample = (path, options) => {
  const tree = new Arborist.Node({ path, pkg: { name: 'app', version: '1.0.0' } })
  const arb = new Arborist({ path, offline: true, idealTree: tree, ...options })
  const meta = new Arborist.Shrinkwrap({ path })
  meta.reset()
  tree.meta = meta
  arb[load] = async () => {}
  arb[diff] = async () => {}
  arb[save] = async () => {}
  const flat = { children: new Map(), fsChildren: new Set(), realpath: path }
  arb.createIsolatedTree = async () => flat
  return { arb, tree, flat, state: { validated: new Set(), createdLinks: new Set() } }
}

t.test('constructor and call strategies, tree restoration on failure', async t => {
  const path = resolve(t.testdir(), 'missing')
  const { arb, tree, flat, state } = sample(path, { installStrategy: 'linked' })
  arb.actualTree = new Arborist.Node({ path, pkg: { name: 'old' } })
  const error = new Error('diff failed')
  arb[diff] = async () => {
    t.equal(arb.idealTree, flat)
    t.equal(state.logical, tree)
    t.ok(state.linkedActual)
    throw error
  }
  t.equal(await entry.reify(arb, state, { omit: ['dev', 'dev'] }).catch(e => e), error)
  t.same([...state.omit], ['dev'])
  t.equal(arb.idealTree, tree)
  t.equal(state.logical, null)
  t.equal(state.linkedActual, null)
  t.ok(fs.statSync(path).isDirectory())
})

t.test('previews and unsupported global lock-only preserve the filesystem', async t => {
  const path = resolve(t.testdir(), 'absent')
  for (const opts of [{ dryRun: true }, { global: true, dryRun: true }]) {
    const { arb, tree, flat, state } = sample(path, opts)
    arb[diff] = () => t.equal(arb.idealTree, opts.global ? tree : flat)
    t.equal(await entry.reify(arb, state, { installStrategy: 'linked' }), tree)
    t.equal(arb.idealTree, null)
  }
  const { arb, state } = sample(path, { global: true, packageLockOnly: true })
  await t.rejects(entry.reify(arb, state, {}), { code: 'ESHRINKWRAPGLOBAL' })
  t.notOk(fs.existsSync(path))
})

t.test('capture the logical inventory now and await its result later', async t => {
  const path = t.testdir()
  const { arb, tree, flat, state } = sample(path, { workspaces: ['one'], includeWorkspaceRoot: true })
  arb.idealTree = flat
  state.logical = tree
  const set = new Set()
  arb.workspaceDependencySet = (...args) => {
    t.same(args, [tree, ['one'], true])
    return set
  }
  let done
  await entry.quick(arb, state, { load (inventory, options) {
    t.equal(inventory, tree)
    t.not(options, arb.options)
    t.equal(options.filterSet, set)
    return new Promise(resolve => { done = resolve })
  } })
  state.logical = null
  t.ok(arb.auditReport instanceof Promise)
  done('ready')
  t.equal(await arb.auditReport, 'ready')
  arb.options.workspaces = []
  await entry.quick(arb, state, { load: async item => item })
  t.equal(await arb.auditReport, flat)
  arb.options.audit = false
  await entry.quick(arb, state)
  t.equal(arb.auditReport, null)
})
