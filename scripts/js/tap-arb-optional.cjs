'use strict'

const t = require('tap')
const optional = require('../vnpm-adapter/workspaces/arborist/lib/optional-set.js')
const node = () => ({ edgesIn: new Set(), edgesOut: new Map() })
const link = (from, to, flags = {}) => {
  const edge = { from, to, ...flags }
  from?.edgesOut.set(edge, edge)
  to.edgesIn.add(edge)
  return edge
}

t.test('shared child and inert sibling', t => {
  const [a, b, shared, leaf] = Array.from({ length: 4 }, node)
  link(a, shared)
  link(b, shared)
  link(a, leaf)
  link(leaf, a)
  const ids = set => [...set].map(n => [a, b, shared, leaf].indexOf(n))
  t.strictSame(ids(optional(a)), [0, 3])
  a.inert = true
  t.strictSame(ids(optional(b)), [1, 2])
  link(undefined, shared, { optional: true })
  t.strictSame(ids(optional(b)), [1])
  t.end()
})

t.test('the upstream boundary is not examined as a live user', t => {
  const [a, b] = [node(), node()]
  const edge = link(a, b, { optional: true })
  Object.defineProperty(a, 'inert', { get () { throw new Error('outside') } })
  t.equal(edge.to, b)
  const set = optional(b)
  t.equal(set.size, 1)
  t.ok(set.has(b))
  t.end()
})
