'use strict'

const t = require('tap')
const { Node, Shrinkwrap } = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const { OK, REPLACE, KEEP, CONFLICT } = require('../vnpm-adapter/workspaces/arborist/lib/can-place-dep.js')
const unit = '../vnpm-adapter/workspaces/arb-ideal-placement.cjs'
const { enqueue, place } = require(unit)

const setup = save => {
  const trackers = []
  const root = new Node({ path: process.cwd(), pkg: { name: 'project' } })
  const meta = new Shrinkwrap({ path: root.path })
  meta.reset()
  root.meta = meta
  const arb = {
    options: { save }, idealTree: root, addTracker: (...args) => trackers.push(args),
    [Symbol.for('updateNames')]: [],
  }
  const state = {
    depsQueue: [], depsSeen: new Set(), requests: new Set(), manifests: new Map(),
    linkNodes: new Set(), loadFailures: new Set(),
    async manifest (spec) { return { name: spec.name, version: '1.0.0' } },
  }
  return { root, trackers, arb, state }
}
const trial = (canPlaceSelf = OK) => {
  const edge = {}
  return { placed: { errors: [], edgesIn: new Set([edge]), edgesOut: new Map(), package: {} },
    children: [], edge, canPlace: { canPlaceSelf }, needEvaluation: new Set() }
}

t.test('requeue only affected incoming nodes and preserve observation order', t => {
  for (const code of [OK, REPLACE]) {
    for (const save of [undefined, true, false]) {
      for (const requested of [false, true]) {
        const { trackers, arb, state } = setup(save)
        state.requestedTreeMutation = requested
        const previous = { name: 'old', location: 'old' }
        const fresh = { name: 'new', location: 'new' }
        const again = { name: 'again' }
        state.depsSeen.add(previous)
        state.depsSeen.add(again)
        const pd = trial(code)
        pd.placed.errors.push(new Error('fixture'))
        pd.needEvaluation.add(again)
        pd.placed.edgesIn.add({ valid: true })
        pd.placed.edgesIn.add({ peerConflicted: true })
        pd.placed.edgesIn.add({ from: previous, valid: false })
        pd.placed.edgesIn.add({ from: fresh, valid: false })
        enqueue(arb, state, pd, [])
        t.equal(state.loadFailures.has(pd.placed), true)
        t.equal(state.mutateTree, true)
        const retry = code === REPLACE || save === true || (save === false && requested)
        t.equal(state.depsSeen.has(previous), !retry)
        t.equal(state.depsSeen.has(again), false)
        t.strictSame(trackers, code === OK ? [['idealTree', 'new', 'new']] : [])
        t.equal(state.depsQueue.length, retry ? 4 : 3)
        if (retry) {
          t.equal(state.depsQueue[0], previous)
        }
        t.equal(state.depsQueue.at(-3), fresh)
        t.equal(state.depsQueue.at(-2), pd.placed)
        t.equal(state.depsQueue.at(-1), again)
      }
    }
  }
  t.end()
})

t.test('depth-first reverse siblings, shared placements, and skipped parent', t => {
  const { arb, state } = setup(false)
  const top = { children: [] }
  const left = trial()
  const right = trial(KEEP)
  const shared = trial()
  top.children.push(left, right)
  left.children.push(shared)
  right.children.push(shared)
  shared.children.push(top)
  enqueue(arb, state, top, [])
  t.equal(state.depsQueue.length, 3)
  t.equal(state.depsQueue[0], right.placed)
  t.equal(state.depsQueue[1], shared.placed)
  t.equal(state.depsQueue[2], left.placed)
  t.end()
})

t.test('debug conflict carries the original placement', t => {
  const { arb, state } = setup(false)
  const pd = trial(CONFLICT)
  const debug = require.resolve('../vnpm-adapter/workspaces/arborist/lib/debug.js')
  const path = require.resolve(unit)
  const saved = [require.cache[debug], require.cache[path], process.env.ARBORIST_DEBUG]
  try {
    for (const enabled of ['0', '1']) {
      process.env.ARBORIST_DEBUG = enabled
      delete require.cache[debug]
      delete require.cache[path]
      const check = require(unit).enqueue
      if (enabled === '1') {
        const error = t.throws(() => check(arb, state, pd, []), { message: 'placed with canPlaceSelf=CONFLICT' })
        t.equal(error.placeDep, pd)
      } else {
        check(arb, state, pd, [])
      }
    }
  } finally {
    require.cache[debug] = saved[0]
    require.cache[path] = saved[1]
    if (saved[2] === undefined) {
      delete process.env.ARBORIST_DEBUG
    } else {
      process.env.ARBORIST_DEBUG = saved[2]
    }
  }
  t.strictSame(state.depsQueue, [])
  t.end()
})

t.test('real placement and prefetch retry boundaries', async t => {
  for (const code of [null, 'ENOENT', 'EAPIPROTOCOL']) {
    const { arb, state, root } = setup(true)
    root.package = { name: 'project', dependencies: { x: '1' } }
    const edge = root.edgesOut.get('x')
    const parent = new Node({ path: root.path, sourceReference: root })
    const dep = new Node({ parent, pkg: { name: 'x', version: '1.0.0', dependencies: { y: '^1' } } })
    const error = Object.assign(new Error('read'), { code })
    if (code) {
      state.manifest = async () => { throw error }
    }
    const run = place(arb, state, root, [{ edge, dep }])
    if (code === 'EAPIPROTOCOL') {
      await t.rejects(run, error)
    } else {
      await run
    }
    t.equal(state.manifests.has('y@^1'), !code)
    t.equal(state.depsQueue[0], edge.to)
    t.equal(edge.to.version, '1.0.0')
    t.equal(state.loadFailures.size, 0)
  }
  const { arb, state } = setup()
  const link = { isLink: true, target: {} }
  await place(arb, state, { edgesOut: [{ to: link }, { to: { isLink: true } }, {}] }, [])
  t.equal(state.linkNodes.has(link), true)
  t.equal(state.linkNodes.size, 1)
})
