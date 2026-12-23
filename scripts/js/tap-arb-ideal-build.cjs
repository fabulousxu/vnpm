'use strict'

const t = require('tap')
const build = require('../vnpm-adapter/workspaces/arb-ideal-build.cjs')
const { Node } = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const { DepsQueue } = require('../vnpm-adapter/workspaces/arb-ideal-queue.cjs')
const fixture = () => {
  const effects = []
  const tree = { name: 'root', package: { bundleDependencies: ['inner'] }, location: '', edgesOut: new Map(),
    assertRootOverrides () { effects.push('check') } }
  tree.root = tree.target = tree
  class Host {
    constructor (options) { this.opts = options }
    async loadActual (options) {
      effects.push(['actual', this.opts.path, options.root.name, options.ignoreMissing])
    }
  }
  const arb = {
    constructor: Host, idealTree: tree, cache: 'cache', options: {
      registry: 'https://r.example/repo/', allowRemote: 'none', replaceRegistryHost: 'npmjs',
    },
    addTracker (...args) { effects.push(['add', ...args]) },
    finishTracker (...args) { effects.push(['finish', ...args]) },
  }
  const state = {
    complete: true, depsSeen: new Set(), depsQueue: [], linkNodes: new Set(), peerSetSource: new WeakMap(),
    requests: new Set(), loadFailures: new Set(),
    async withTmp (cache, opts, fn) {
      t.equal(cache, arb.cache)
      t.not(opts, arb.options)
      t.strictSame(opts, arb.options)
      effects.push('open')
      try {
        return await fn('work')
      } finally {
        effects.push('close')
      }
    },
    async extract (source, path, opts) {
      t.equal(opts.Arborist, Host)
      t.equal(opts.resolved, source)
      t.equal(path, 'work')
      effects.push(['extract', source, opts.integrity, opts.allowRemote, opts.replaceRegistryHost])
    },
  }
  const push = (name, changes = {}) => {
    const node = { name, root: tree, package: { bundleDependencies: ['inner'] },
      location: 'node_modules/' + name, resolved: 'https://r.example/repo/p.tgz',
      integrity: 'digest', edgesOut: new Map(), edgesIn: [{ name: 'p', spec: '1', valid: true }], ...changes }
    state.depsQueue.push(node)
    return node
  }
  return { tree, arb, state, effects, push }
}

t.test('bundle inspection and actual subtree loading', async t => {
  const { arb, state, effects, push } = fixture()
  push('removed', { root: {} })
  state.depsSeen.add(push('visited'))
  push('inert', { inert: true })
  push('plain', { package: {} })
  push('empty', { package: { bundleDependencies: [] } })
  push('unresolved', { resolved: null })
  push('file', { resolved: 'file:/local/p.tgz' })
  push('registry')
  const timers = []
  const record = (event, key) => timers.push([event, key])
  process.on('time', record)
  try {
    await build(arb, state)
  } finally {
    process.off('time', record)
  }
  const names = ['root', 'registry', 'file', 'unresolved', 'empty', 'plain', 'inert']
  const loc = name => name === 'root' ? '' : 'node_modules/' + name
  const finish = name => ['finish', 'idealTree', name, loc(name)]
  const expected = ['check', ['add', 'idealTree', 'root', ''], finish('root')]
  for (const name of names.slice(1)) {
    if (name === 'registry' || name === 'file') {
      const data = name === 'registry' ? ['https://r.example/repo/p.tgz', 'digest', 'all', 'never']
        : ['file:/local/p.tgz', 'digest', 'none', 'npmjs']
      expected.push('open', ['extract', ...data], ['actual', 'work', name, true], 'close')
    }
    expected.push(finish(name))
  }
  t.strictSame(effects, expected)
  t.strictSame(timers, [['start', 'idealTree:buildDeps'], ...names.flatMap(name =>
    ['start', 'end'].map(event => [event, 'idealTree:' + (loc(name) || '#root')])), ['end', 'idealTree:buildDeps']])
  t.equal(state.currentDep, null)
  t.equal(state.depsSeen.size, 8)
})

t.test('cleanup on extraction failure and no speculative work after a rejection', async t => {
  const { arb, state, push, effects } = fixture()
  const pending = push('remaining')
  const item = push('failed')
  const error = new Error('fixture unavailable')
  state.extract = async () => { throw error }
  await t.rejects(build(arb, state), error)
  t.equal(effects.at(-1), 'close')
  t.equal(state.currentDep, item)
  t.equal(state.depsQueue[0], pending)
  t.equal(state.depsSeen.has(pending), false)
})

t.test('continue after resolving a previously unseen link', async t => {
  const { arb, state } = fixture()
  const tree = new Node({ path: process.cwd(), pkg: { name: 'project' } })
  const child = new Node({ parent: tree, pkg: { name: 'linked' } })
  arb.idealTree = tree
  state.depsQueue = new DepsQueue()
  state.linkNodes.add({ root: tree, target: child })
  state.complete = false
  await build(arb, state)
  t.equal(state.depsSeen.has(child), true)
  t.equal(state.linkNodes.size, 0)
  t.equal(state.depsQueue.length, 0)
  t.equal(state.currentDep, null)
})
