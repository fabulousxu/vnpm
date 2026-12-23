'use strict'

const t = require('tap')
const load = require('../vnpm-adapter/workspaces/arb-ideal-peers.cjs')

const scenario = ({ force = false, strict = false, mine = true, present, other = true } = {}) => {
  const arb = { options: { force } }
  const state = { strictPeerDeps: strict, loadFailures: new Set() }
  const seen = []
  const current = { explain () { seen.push('current'); return { name: 'old' } } }
  const constraint = { explain () { seen.push('constraint'); return { name: 'parent' } } }
  const sourceReference = { isProjectRoot: mine, resolve: () => present }
  const parent = { sourceReference, edgesOut: new Map(other ? [['x', constraint]] : []) }
  const node = { parent, edgesOut: new Map(), resolve: () => current }
  const peer = name => {
    const edge = { from: node, name, peer: true, type: 'peer', to: null, valid: false,
      explain () { seen.push('peer'); return { name } } }
    node.edgesOut.set(name, edge)
    return edge
  }
  const x = peer('x')
  const required = new Set([node])
  const visit = fn => load(arb, state, fn, node, required)
  return { visit, parent, constraint, peer, x, node, current, state, required, seen }
}

t.test('ordered peers, rechecked after recursion and stop after detachment', async t => {
  const { visit, node, x, peer, parent, required } = scenario({ other: false })
  const later = peer('z')
  const stable = peer('zz')
  stable.to = {}
  stable.valid = true
  peer('ordinary').peer = false
  const early = peer('a')
  const calls = []
  t.equal(await visit(async (edge, at, advisory, need) => {
    t.equal(at, parent)
    t.equal(advisory, null)
    t.equal(need, required)
    calls.push(edge.name)
    if (edge === early) {
      x.valid = true
      x.to = {}
    }
    if (edge === later) {
      node.parent = null
    }
  }), node)
  t.strictSame(calls, ['a', 'z'])
  t.equal(node.parent, null)
  const detached = scenario()
  detached.peer('y')
  await detached.visit(async (edge, at, advisory, need) => {
    t.equal(edge, detached.constraint)
    t.equal(advisory, detached.x)
    const dep = {}
    need.add(dep)
    detached.node.parent = null
    return dep
  })
  t.equal(detached.x.peerConflicted, undefined)
  t.equal(detached.node.parent, null)
  const mark = scenario()
  mark.peer('y')
  await mark.visit(async () => {
    mark.node.parent = null
    return {}
  })
  t.equal(mark.x.peerConflicted, true)
})

t.test('optional peer with and without a satisfactory provider', async t => {
  for (const value of [null, false, true]) {
    const present = value === null ? null : { satisfies: e => { t.equal(e.name, 'x'); return value } }
    const s = scenario({ other: false, present })
    s.x.type = 'peerOptional'
    const calls = []
    await s.visit(async edge => { calls.push(edge.name) })
    t.strictSame(calls, value === false ? ['x'] : [])
  }
})

t.test('failure, tolerance, origin and explanation order', async t => {
  for (const allow of ['force', 'foreign', 'optional', 'failed', 'valid', 'strict', 'owned']) {
    const s = scenario({ mine: !['foreign', 'strict'].includes(allow), strict: allow === 'strict', force: allow === 'force' })
    const run = () => s.visit(async (edge, parent, advisory, required) => {
      t.equal(edge, s.constraint)
      t.equal(parent, s.parent)
      t.equal(advisory, s.x)
      const dep = {}
      if (allow !== 'optional') {
        required.add(dep)
      }
      if (allow === 'failed') {
        s.state.loadFailures.add(dep)
      }
      if (allow === 'valid') {
        s.x.valid = true
      }
      return dep
    })
    if (allow === 'owned' || allow === 'strict') {
      await t.rejects(run(), { message: 'unable to resolve dependency tree', code: 'ERESOLVE',
        force: false, strictPeerDeps: allow === 'strict', current: { name: 'old' },
        currentEdge: { name: 'parent' }, edge: { name: 'x' } })
      t.strictSame(s.seen, ['current', 'constraint', 'peer'])
    } else {
      t.equal(await run(), s.node)
      t.equal(s.x.peerConflicted, allow === 'valid' ? undefined : true)
    }
  }
})

t.test('independent trial and a second placement only if replaceable', async t => {
  for (const mode of ['replace', 'fail', 'optional', 'failed', 'force']) {
    const s = scenario({ other: false, force: mode === 'force' })
    s.x.to = s.current
    if (mode === 'failed') {
      s.state.loadFailures.add(s.current)
    }
    if (mode === 'optional') {
      s.required.delete(s.node)
    }
    const calls = []
    const work = s.visit(async (edge, parent, advisory, required) => {
      t.equal(edge, s.x)
      t.equal(required, s.required)
      t.equal(advisory, null)
      calls.push(parent === s.parent ? 'parent' : parent)
      return { canReplace (current) { t.equal(current, s.current); return mode === 'replace' } }
    })
    if (mode === 'fail') {
      await t.rejects(work, { code: 'ERESOLVE', currentEdge: null })
      t.strictSame(s.seen, ['current', 'peer'])
    } else {
      t.equal(await work, s.node)
    }
    t.strictSame(calls, mode === 'replace' ? [null, 'parent'] : [null])
    t.equal(s.x.peerConflicted, undefined)
  }
})
