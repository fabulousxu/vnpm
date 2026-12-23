'use strict'

const t = require('tap')
const resolve = require('../vnpm-adapter/workspaces/arb-ideal-links.cjs')

const setup = follow => {
  const tree = {}
  const trackers = []
  const arb = { idealTree: { target: tree }, addTracker: (...args) => trackers.push(args) }
  const state = { follow, depsQueue: [], depsSeen: new Set(), linkNodes: new Set() }
  const link = (name, inside, parent, fsParent) => {
    const target = {
      name, location: 'dir/' + name, parent, fsParent,
      isDescendantOf (root) {
        t.equal(root, tree)
        return inside
      },
    }
    const entry = { root: arb.idealTree, target }
    state.linkNodes.add(entry)
    return entry
  }
  return { arb, tree, state, link, trackers }
}

t.test('live targets get overrides before enqueue, including newly added entries', t => {
  const { arb, tree, state, link, trackers } = setup(true)
  const stale = link('removed', true, tree)
  stale.root = {}
  const first = link('first', false, null, null)
  first.overrides = { name: 'x', value: '2' }
  let next
  first.target.updateOverridesEdgeInAdded = overrides => {
    t.equal(overrides, first.overrides)
    t.equal(state.linkNodes.has(first), false)
    t.equal(state.depsQueue.length, 0)
    t.equal(trackers.length, 0)
    next = link('next', true, null, tree)
  }
  const seen = link('seen', true, tree)
  state.depsSeen.add(seen.target)
  t.equal(resolve(arb, state), true)
  t.equal(state.linkNodes.size, 0)
  t.equal(state.depsQueue.length, 2)
  t.equal(state.depsQueue[0], first.target)
  t.equal(state.depsQueue[1], next.target)
  t.strictSame(trackers, [['idealTree', 'first', 'dir/first'], ['idealTree', 'next', 'dir/next']])
  t.end()
})

t.test('boundaries, unseen attached nodes and prior work', t => {
  const { arb, tree, state, link, trackers } = setup(false)
  link('outside', false, tree)
  link('orphan', true)
  t.equal(resolve(arb, state), false)
  t.strictSame(trackers, [])
  t.equal(state.linkNodes.size, 0)
  const child = link('child', true, tree)
  t.equal(resolve(arb, state), true)
  t.equal(state.depsQueue[0], child.target)
  t.equal(resolve(arb, state), true)
  t.equal(state.depsQueue.length, 1)
  t.end()
})

t.test('leave subsequent links pending if override propagation throws', t => {
  const { arb, tree, state, link, trackers } = setup(true)
  const bad = link('bad', true, tree)
  const rest = link('rest', false)
  const failed = new Error('override')
  bad.overrides = {}
  bad.target.updateOverridesEdgeInAdded = () => { throw failed }
  t.equal(t.throws(() => resolve(arb, state)), failed)
  t.strictSame(trackers, [])
  t.equal(state.linkNodes.size, 1)
  t.equal(state.linkNodes.has(rest), true)
  t.equal(resolve(arb, state), true)
  t.equal(state.depsQueue[0], rest.target)
  t.end()
})
