'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const trees = require('../vnpm-adapter/workspaces/arb-reify-trees.cjs')
const inject = require('./fixtures/vnpm-inject.cjs')
const load = Symbol.for('loadTrees')
const diff = Symbol.for('diffTrees')

t.test('load both trees in parallel, except for global and lock-only requests', async t => {
  for (const opts of [{}, { dryRun: true }, { global: true }, { packageLockOnly: true }]) {
    const arb = new Arborist({ ...opts, offline: true })
    const order = []
    const requests = new Set()
    Object.defineProperty(arb, 'explicitRequests', { get: () => new Set(requests) })
    const gate = Promise.withResolvers()
    arb.buildIdealTree = async options => {
      order.push('ideal')
      t.equal(options.complete, !!(opts.packageLockOnly || opts.dryRun))
      t.equal(options.source, 'supplied')
      await gate.promise
      arb.idealTree = { edgesOut: new Map([['edge', {}]]) }
      order.push('ready')
    }
    arb.loadActual = async options => {
      order.push('actual')
      t.equal(options.ignoreMissing, true)
      if (opts.global) {
        const { filter } = options
        const root = { isProjectRoot: true }
        t.ok(filter(root, 'before'))
        requests.add({ name: 'added' })
        t.ok(filter({}, 'nested'))
        t.ok(filter(root, 'added'))
        t.ok(filter(root, 'edge'))
        t.notOk(filter(root, 'unrelated'))
      } else {
        t.notOk('filter' in options)
      }
    }
    const task = arb[load]({ source: 'supplied', complete: 'ignore' })
    t.same(order, opts.global || opts.packageLockOnly ? ['ideal'] : ['actual', 'ideal'])
    gate.resolve()
    await task
    t.same(order, opts.packageLockOnly ? ['ideal', 'ready']
      : opts.global ? ['ideal', 'ready', 'actual'] : ['actual', 'ideal', 'ready'])
  }
  const cause = new Error('ideal failed')
  const global = new Arborist({ global: true })
  global.buildIdealTree = async () => { throw cause }
  global.loadActual = () => t.fail('actual called after ideal rejection')
  t.equal(await global[load]().catch(err => err), cause)
})

t.test('real diff ignores missing requests, retaining exact global node references', t => {
  const path = t.testdir()
  const root = () => new Arborist.Node({ path, pkg: { name: 'root' } })
  const actualTree = root()
  const idealTree = root()
  const selected = new Arborist.Node({ parent: idealTree, pkg: { name: 'selected', version: '1.0.0' } })
  const old = new Arborist.Node({ parent: actualTree, pkg: { name: 'old', version: '2.0.0' } })
  const arb = new Arborist({ path, global: true, actualTree, idealTree })
  Object.defineProperty(arb, 'explicitRequests', { value: new Set([{ name: 'selected' }, { name: 'old' }]) })
  t.equal(arb[diff](), undefined)
  t.ok(arb.diff.filterSet.has(selected))
  t.ok(arb.diff.filterSet.has(old))
  t.equal(arb.diff.children.length, 2)
  arb.options.packageLockOnly = true
  const original = arb.diff
  arb[diff]()
  t.equal(arb.diff, original)
  t.end()
})

t.test('linked wrapper filters use only the ideal-side workspace and root children', t => {
  const mod = inject('arb-reify-trees.cjs', { 'arborist/lib/diff.js': { calculate: input => input } })
  const tree = label => ({
    children: new Map([['ws', label + '-workspace']]),
    edgesOut: new Map([['ws', { type: 'workspace', to: 'skip' }], ['missing', {}], ['a', { to: label + '-dep' }]]),
  })
  const arb = { options: { workspacesEnabled: true, includeWorkspaceRoot: true, workspaces: ['ws', 'unknown'] },
    actualTree: tree('old'), idealTree: tree('new') }
  const state = { omit: new Set(['dev']), linkedActual: {} }
  mod.diff(arb, state)
  t.equal(arb.diff.actual, state.linkedActual)
  t.equal(arb.diff.omit, state.omit)
  t.same(arb.diff.filterNodes, ['new-workspace', 'new-dep'])
  mod.diff(arb, {})
  t.same(arb.diff.filterNodes, ['new-workspace', 'old-workspace', 'new-dep', 'old-dep'])
  arb.options.workspacesEnabled = false
  mod.diff(arb, {})
  t.same(arb.diff.filterNodes, ['new-dep', 'old-dep'])
  arb.options.workspacesEnabled = true
  arb.options.includeWorkspaceRoot = false
  mod.diff(arb, {})
  t.same(arb.diff.filterNodes, ['new-workspace', 'old-workspace'])
  arb.options.includeWorkspaceRoot = true
  arb.options.workspaces = []
  mod.diff(arb, {})
  t.same(arb.diff.filterNodes, [])
  t.equal(typeof trees.load, 'function')
  t.end()
})
