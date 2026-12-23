'use strict'

const t = require('tap')
const prepare = require('../vnpm-adapter/workspaces/arb-ideal-settings.cjs')
const names = Symbol.for('updateNames')
const all = Symbol.for('updateAll')

t.test('normalize and preserve constructor options', t => {
  const opts = { add: ['x'], rm: ['x'], update: ['a'] }
  const arb = { options: opts }
  const state = {}
  const reset = prepare(arb, state, { add: [], rm: false, update: null })
  t.same(reset, { add: null, rm: null, update: null })
  t.same(opts, { add: ['x'], rm: ['x'], update: ['a'] })
  t.same(state, { complete: false, preferDedupe: false, prune: true,
    mutateTree: false, requestedTreeMutation: false })
  const merged = prepare(arb, state, { complete: 1, preferDedupe: 'yes', prune: false })
  t.equal(arb[names], opts.update)
  t.equal(merged.rm, opts.rm)
  t.equal(merged.add, opts.add)
  t.equal(arb[all], undefined)
  t.same(state, { complete: true, preferDedupe: true, prune: false,
    mutateTree: true, requestedTreeMutation: true })
  t.end()
})

t.test('observable update names, including on remove failure', t => {
  const arb = { options: { global: true } }
  const state = {}
  t.throws(() => prepare(arb, state, { add: '', rm: [] }), {
    message: 'global requires add, rm, or update option',
  })
  prepare(arb, state, { add: ['x'] })
  t.equal(state.mutateTree, true)
  prepare(arb, state, { rm: ['x'] })
  t.equal(state.mutateTree, true)
  prepare(arb, state, { update: true })
  t.equal(arb[all], true)
  t.equal(state.mutateTree, true)
  const named = { all: false, names: ['a', '@s/b'] }
  prepare(arb, state, { update: named })
  t.equal(arb[names], named.names)
  t.equal(state.mutateTree, true)
  t.throws(() => prepare(arb, state, { update: ['x@1'] }), {
    code: 'EUPDATEARGS', message: 'Update arguments must only contain package names, eg:\n    npm update x',
  })
  t.equal(arb[names], named.names)
  const replace = { all: true, names: ['x@1'] }
  t.throws(() => prepare(arb, state, { update: replace, rm: ['./a'] }), {
    code: 'ERMARGS', message: 'Remove arguments must only contain package names, eg:\n    npm rm <pkg>',
  })
  t.same(replace.names, [])
  t.equal(arb[names], replace.names)
  t.equal(arb[all], true)
  t.throws(() => prepare(arb, state, { update: 'x' }), TypeError)
  t.end()
})
