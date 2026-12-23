'use strict'

process.env.ARBORIST_DEBUG = '1'
const assert = require('node:assert/strict')
const { call } = require('../../workspaces/arb-client.cjs')
const { run } = require('./arb-live.cjs')
const Placement = require('../../workspaces/arborist/lib/can-place-dep.js')

const source = () => ({
  isTop: true,
  isProjectRoot: true,
  root: { inventory: new Map([['b', { packageName: 'b' }], ['a', { version: '1' }]]) },
  children: new Map(), edgesOut: new Map(),
  * ancestry () { yield this },
})
const node = name => ({ name, errors: [], edgesOut: new Map(), edgesIn: new Set(), satisfies: () => true })

// Cover the two replacement attempts, the intervening keep, and the
// distinct peer and entry fallbacks. Preserve calls even after a conflict.
const existing = (mask, ...versions) => (C, effects) => {
  const [old, next] = versions.length ? versions : ['1.0.0', mask & 1 ? '0.5.1' : '1.2.3']
  const ask = (label, n) => {
    effects.push(label)
    return !!(mask & (1 << n))
  }
  const target = source()
  const edge = { name: 'x', get peer () { return ask('peer', 1) }, from: mask & 4 ? target : source() }
  const current = { ...node('x'), get version () { effects.push('old'); return old },
    satisfies: () => ask('accepted', 3) }
  const dep = { ...node('x'), get version () { effects.push('new'); return next },
    matches: () => ask('same', 4), canReplace: () => ask('replaceable', 5) }
  const trial = {
    current, target, edge, dep,
    preferDedupe: !!(mask & 64), explicitRequest: !!(mask & 128),
    get edgeOverride () { return ask('override', 8) },
    get deepestNestingTarget () { return ask('deepest', 9) ? target : null },
    parent: mask & 1024 ? {} : null,
    canPlacePeers: state => ask(state.description, 11) ? C.CONFLICT : state,
    auditReport: mask & 4096 ? { isVulnerable: v => ask(v === current ? 'current' : 'candidate',
      v === current ? 13 : 14) } : null,
  }
  return C.prototype.checkCanPlaceCurrent.call(trial).description
}

const empty = mask => (C, effects) => {
  const target = source()
  const edges = Array.from({ length: 3 }, (_, i) => ({
    from: { isDescendantOf: p => {
      assert.equal(p, target)
      effects.push(['descendant', i])
      return mask & (1 << (3 * i))
    } },
    get valid () { effects.push(['valid', i]); return mask & (2 << (3 * i)) },
    index: i,
  }))
  target.resolve = name => { effects.push(['resolve', name]); return { edgesIn: new Set(edges) } }
  const dep = { satisfies: e => { effects.push(['accepted', e.index]); return mask & (4 << (3 * e.index)) } }
  const trial = {
    target, dep, name: 'x', peerEntryEdge: { from: mask & 512 ? target : {} },
    canPlacePeers: state => { effects.push(state.description); return state },
  }
  return C.prototype.checkCanPlaceNoCurrent.call(trial).description
}

const initial = mask => (C, effects) => {
  const edge = { get peer () { effects.push('peer'); return mask & 1 } }
  const trial = {
    target: { get isTop () { effects.push('top'); return mask & 2 } },
    targetEdge: mask & 4 ? edge : null, edge: mask & 8 ? edge : {},
    current: mask & 16 ? {} : null,
    dep: { errors: mask & 32 ? [1] : [], satisfies: e => {
      effects.push(['satisfies', e === edge])
      return mask & 64
    } },
    checkCanPlaceCurrent: () => { effects.push('current'); return C.KEEP },
    checkCanPlaceNoCurrent: () => { effects.push('empty'); return C.REPLACE },
  }
  return C.prototype.checkCanPlace.call(trial).description
}

const graph = mask => C => {
  const from = source()
  const nodes = ['x', 'y', 'z'].map(node)
  for (const [i, v] of nodes.entries()) {
    for (const [j, to] of nodes.entries()) {
      if (mask & (1 << (3 * i + j))) {
        v.edgesOut.set(to.name, { name: to.name, from: v, peer: true, to })
      }
    }
    if (mask & (512 << i)) {
      from.edgesOut.set(v.name, { name: v.name, from, peer: false })
      v.satisfies = e => !!e.peer
    }
  }
  const edge = { from, name: 'x' }
  const r = new C({ edge, dep: nodes[0], target: from })
  const seen = [r, ...r.allChildren]
  const conflicts = r.conflictChildren.map(child => seen.indexOf(child))
  const trial = c => [c.name, c.description, c.canPlaceSelf.description,
    c.isSource, c.preferDedupe, c.edgeOverride, c.target === from, c.top === r, c.peerEntryEdge === edge,
    seen.indexOf(c.parent), c.peerPath.map(v => nodes.indexOf(v)), c.children.map(v => seen.indexOf(v)),
    c._treeSnapshot, Object.keys(c)]
  const state = seen.map(trial)
  return [state, conflicts, r.canPlacePeers(C.KEEP).description, seen.map(trial)]
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; mask++) {
    await compare(initial(mask))
  }
  for (let mask = 0; mask < 1024; mask++) {
    await compare(empty(mask))
  }
  for (let mask = 0; mask < 32768; mask++) {
    await compare(existing(mask))
  }
  const versions = [undefined, null, '', '1.0.0', 'v1.0.0', '2.0.0-beta.2', '2.0.0+build', {}, 12, 'bad']
  for (const a of versions) {
    for (const b of versions) {
      await compare(existing(32, a, b))
    }
  }
  for (let mask = 0; mask < 4096; mask++) {
    await compare(graph(mask))
  }
  for (const value of [[], {}, 0, false, ['version'], [1, '', '', '']]) {
    const { state } = await protect(() => call('arb.placement', value))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-placement', 'can-place-dep', Placement, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
