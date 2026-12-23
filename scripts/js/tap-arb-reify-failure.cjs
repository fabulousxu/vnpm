'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const failure = require('../vnpm-adapter/workspaces/arb-reify-failure.cjs')
const retirePath = require('../vnpm-adapter/workspaces/arborist/lib/retire-path.js')
const trash = Symbol.for('trashList')
const bundled = Symbol.for('bundledPayloadPaths')
const add = Symbol.for('addNodeToTrashList')
const handle = Symbol.for('handleOptionalFailure')
const item = (name, optional = true) => ({
  path: '/tree/node_modules/' + name, binPaths: ['/tree/.bin/' + name],
  edgesIn: new Set(), edgesOut: new Map(), optional,
})
const edge = (from, to) => {
  const connection = { from, to }
  from.edgesOut.set(to, connection)
  to.edgesIn.add(connection)
}

t.test('optional removal computes closure before changing any flags', async t => {
  const arb = new Arborist()
  const a = item('a')
  const b = item('b')
  const shared = item('shared')
  const user = item('user')
  edge(a, b)
  edge(b, a)
  edge(a, shared)
  edge(user, shared)
  const result = arb[handle](a, Promise.reject(new Error('optional')))
  t.equal(arb[trash].size, 0)
  t.equal(await result, a)
  t.same([...arb[trash]], [a.path, ...a.binPaths, b.path, ...b.binPaths])
  t.equal(a.inert, true)
  t.equal(b.inert, true)
  t.notOk(shared.inert)
  t.notOk(user.inert)
  t.equal(arb[bundled].size, 0)
  const missing = item('missing')
  t.equal(await arb[handle](missing, Promise.reject(null)), missing)
  t.equal(missing.inert, true)
})

t.test('patch failures and nonoptional failures retain the original rejection', async t => {
  const arb = new Arborist()
  const pkg = item('pkg')
  const cause = Object.assign(new Error('patch'), { code: 'EPATCHFAILED' })
  t.equal(await arb[handle](pkg, Promise.reject(cause)).catch(e => e), cause)
  const required = item('required', false)
  const other = new Error('required')
  t.equal(await arb[handle](required, Promise.reject(other)).catch(e => e), other)
  t.equal(await arb[handle](required, Promise.resolve('other')), required)
  t.equal(await arb[handle](pkg, Promise.resolve()), pkg)
  t.equal(arb[trash].size, 0)
})

t.test('record original and retired paths separately, including executable names', t => {
  const arb = new Arborist()
  const pkg = item('pkg')
  const state = { retiredPaths: {} }
  const entries = [pkg.path, ...pkg.binPaths]
  const moves = entries.map(retirePath)
  failure.mark(arb, state, pkg, true)
  t.same([...arb[trash]], moves)
  t.strictSame(state.retiredPaths, Object.fromEntries(entries.map((key, i) => [key, moves[i]])))
  arb[add](pkg, true)
  arb[add](pkg)
  t.same([...arb[trash]], [...moves, ...entries])
  const fresh = new Arborist()
  t.equal(fresh[trash].size, 0)
  t.not(fresh[bundled], arb[bundled])
  t.end()
})
