'use strict'

const assert = require('node:assert/strict')
const { call } = require('../../workspaces/arb-client.cjs')
const { run, old } = require('./arb-live.cjs')
const api = require('../../workspaces/arb-place-conflict.cjs')
const trial = require('../../workspaces/arborist/lib/can-place-dep.js')
const reference = old('@npmcli/arborist/lib/can-place-dep.js')

class Conflicts {
  get isMine () { return api.isMine(this) }
  warnPeerConflict (edge, dep) { return api.warn(this, edge, dep) }
  failPeerConflict (edge, dep) { return api.fail(this, edge, dep) }
  explainPeerConflict (edge, dep) { return api.explain(this, edge, dep) }
}

const ownership = mask => (C, events) => {
  const nodes = Array.from({ length: 4 }, (_, i) => ({
    get isWorkspace () { events.push(['workspace', i]); return !!(mask & (1 << i)) },
    get isProjectRoot () { events.push(['root', i]); return !!(mask & (16 << i)) },
    isTop: i === 2, edgesIn: new Set(), edgesOut: new Map(),
  }))
  const connect = (a, b, peer, valid) => {
    const edge = { from: nodes[a], to: nodes[b], get peer () { events.push(['peer', a, b]); return peer }, valid }
    nodes[a].edgesOut.set(b, edge)
    nodes[b].edgesIn.add(edge)
    return edge
  }
  const edge = connect(0, 3, !!(mask & 256), true)
  connect(1, 0, !!(mask & 512), !!(mask & 1024))
  connect(2, 1, !!(mask & 2048), true)
  connect(3, 0, true, true)
  const c = Object.create(C.prototype)
  c.top = { edge }
  return c.isMine
}

const explanation = (mask, method, args) => (C, events) => {
  const { KEEP, CONFLICT } = C === Conflicts ? trial : reference
  const report = id => function (edge) {
    events.push(['explain', id, arguments.length, edge?.name])
    return { id, requested: edge?.name }
  }
  const installed = { explain: report('installed') }
  const from = {
    isWorkspace: !!(mask & 1),
    resolve (name) { events.push(['resolve', name]); return mask & 2 ? installed : null },
  }
  const edge = name => ({ name, explain: report(name), from })
  const dep = { explain: report('dep') }
  const c = Object.assign(Object.create(C.prototype), {
    top: { edge: edge('top'), dep: { explain: report('topDep') } }, dep, edge: edge('own'),
    current: mask & 4 ? { explain: report('current') } : null,
    force: !!(mask & 8), strictPeerDeps: !!(mask & 16), parent: mask & 32 ? {} : null,
  })
  const child = { current: installed, edge: edge('peer'), dep: { explain: report('child') } }
  const rest = { get current () { events.push('next'); return installed }, edge: edge('next'), dep }
  const skipped = { get current () { events.push('missing'); return null },
    get dep () { throw new Error('discarded child') } }
  c.canPlaceSelf = mask & 64 ? {
    canPlaceSelf: mask & 128 ? CONFLICT : KEEP,
    conflictChildren: mask & 256 ? [skipped, child, rest] : [skipped],
  } : null
  const arg = edge('given')
  try {
    return c[method](...(args ? [arg, { explain: report('givenDep') }] : []))
  } finally {
    events.push(['conflicted', c.edge.peerConflicted, c.top.edge.peerConflicted, arg.peerConflicted])
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 4096; mask++) {
    await compare(ownership(mask))
  }
  for (let mask = 0; mask < 512; mask++) {
    await compare(explanation(mask, 'explainPeerConflict', true))
    for (const args of [true, false]) {
      await compare(explanation(mask, 'warnPeerConflict', args))
      await compare(explanation(mask, 'failPeerConflict', args))
    }
  }
  for (const input of [[], {}, false, 1, '']) {
    const { state } = await protect(() => call('arb.placeConflict', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-place-conflict', 'place-dep', Conflicts, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
