'use strict'

const t = require('tap')
const conflict = require('../vnpm-adapter/workspaces/arb-place-conflict.cjs')
const { KEEP, CONFLICT } = require('../vnpm-adapter/workspaces/arborist/lib/can-place-dep.js')

const node = isWorkspace => ({ isWorkspace, isTop: true, edgesOut: new Map(), edgesIn: new Set() })
t.test('project ownership through regular edges and peer entries', t => {
  const root = node(true)
  const other = node(false)
  const from = node(false)
  const edge = { from, peer: false }
  const trial = { top: { edge } }
  t.equal(conflict.isMine(trial), false)
  edge.peer = true
  const direct = { from: other, valid: true, to: from }
  from.edgesIn.add(direct)
  t.equal(conflict.isMine(trial), false)
  direct.from = root
  t.equal(conflict.isMine(trial), true)
  direct.from = other
  const indirect = { from: root, peer: true, valid: true, to: from }
  from.edgesIn.add(indirect)
  t.equal(conflict.isMine(trial), true)
  root.isWorkspace = false
  t.equal(conflict.isMine(trial), false)
  from.isProjectRoot = true
  t.equal(conflict.isMine(trial), true)
  t.end()
})

t.test('preference and explanations', t => {
  const dep = { explain: edge => edge?.name || 'current' }
  const edge = { name: 'x', explain: () => 'x@*', from: { resolve: () => dep } }
  const trial = {
    edge, dep, current: dep, top: { edge, dep }, strictPeerDeps: true, isMine: true, force: false,
    explainPeerConflict (e, d) { return conflict.explain(this, e, d) },
  }
  t.equal(conflict.select(trial), 'fail')
  t.equal(conflict.select({ ...trial, isMine: false }), 'fail')
  t.equal(conflict.select({ ...trial, isMine: false, strictPeerDeps: false }), 'warn')
  t.throws(() => conflict.fail(trial), { code: 'ERESOLVE', message: 'could not resolve', current: 'current' })
  trial.force = true
  t.equal(conflict.select(trial), 'warn')
  conflict.warn(trial)
  t.equal(edge.peerConflicted, true)
  trial.current = null
  edge.from.resolve = () => null
  t.throws(() => conflict.fail(trial, edge, dep), { peerConflict: { current: null, peer: 'x' } })
  trial.parent = {}
  t.strictSame(conflict.explain(trial, edge, dep).peerConflict, null)
  edge.from.resolve = () => dep
  trial.current = dep
  t.equal(conflict.explain(trial, edge, dep).peerConflict, 'x')
  trial.parent = null
  trial.canPlaceSelf = { canPlaceSelf: CONFLICT }
  t.equal(conflict.explain(trial, edge, dep).peerConflict.current, 'current')
  trial.canPlaceSelf = { canPlaceSelf: KEEP, conflictChildren: [{}, { current: dep, dep, edge }] }
  t.equal(conflict.select(trial), 'self')
  t.strictSame(conflict.explain(trial, edge, dep).peerConflict, { current: 'current', peer: 'x' })
  conflict.warn(trial, edge, dep)
  trial.canPlace = trial.canPlaceSelf
  t.equal(conflict.select(trial), 'placed')
  t.end()
})
