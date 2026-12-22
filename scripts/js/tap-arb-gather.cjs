'use strict'

const t = require('tap')
const gather = require('../vnpm-adapter/workspaces/arborist/lib/gather-dep-set.js')
const { call } = require('../vnpm-adapter/workspaces/arb-client.cjs')

const node = () => ({ edgesOut: new Map(), edgesIn: new Set() })
const connect = (from, to) => {
  const edge = { from, to }
  from.edgesOut.set(edge, edge)
  to?.edgesIn.add(edge)
  return edge
}

t.test('discovery order and rescans with an immediately visible removal', t => {
  const [a, b, c, d, external] = Array.from({ length: 5 }, node)
  const ab = connect(a, b)
  const bc = connect(b, c)
  const ca = connect(c, a)
  connect(a, null)
  const cd = connect(c, d)
  const exc = connect(external, c)
  const calls = []
  const keep = e => {
    calls.push(e)
    return true
  }
  t.same([...gather([a, a], keep)], [])
  t.strictSame(calls.map(e => [ab, bc, ca, cd, exc].indexOf(e)), [0, 1, 2, 3, 4, 3, 2, 0])
  t.same([...gather([a], e => e !== exc)].map(n => [a, b, c, d].indexOf(n)), [0, 1, 2, 3])
  t.same([...gather([], keep)], [])
  t.throws(() => gather([a], () => { throw new Error('filter') }), { message: 'filter' })
  t.end()
})

t.test('wave order and incoming owner evidence', t => {
  t.strictSame(call('arb.gather', ['wave', 2, [2, 3, 2, 3, 4]]), [3, 4])
  t.strictSame(call('arb.gather', ['prune', [1, 2, 3], [[1, 0], [2, 1]]]), [true, [3]])
  t.throws(() => call('arb.gather', ['prune', [1, 2, 3], [[1, 2]]]), { code: 'EAPIPROTOCOL' })
  t.end()
})
