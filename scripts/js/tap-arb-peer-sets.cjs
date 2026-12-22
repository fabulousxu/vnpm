'use strict'

const t = require('tap')
const peers = require('../vnpm-adapter/workspaces/arborist/lib/peer-entry-sets.js')
const node = flags => ({ edgesIn: new Set(), edgesOut: new Map(), ...flags })
const link = (from, to, peer = true, valid = true) => {
  const edge = { from, to, peer, valid }
  from.edgesOut.set(edge, edge)
  to?.edgesIn.add(edge)
  return edge
}

t.test('only directed peer paths reach an entry', t => {
  const [a, b, c, d] = [node({ isTop: true }), node(), node(), node()]
  const ab = link(a, b)
  const another = link(a, b, false)
  const ac = link(a, c, false)
  const bd = link(b, d)
  link(c, d)
  link(d, null)
  link(b, a, true, false)
  const groups = peers(b)
  t.equal(groups.size, 2)
  t.ok(groups.has(ab))
  t.ok(groups.has(another))
  t.notOk(groups.has(ac))
  t.notOk(groups.has(bd))
  t.not(groups.get(ab), groups.get(another))
  t.strictSame([...groups.get(ab)].map(n => [a, b, c, d].indexOf(n)), [1, 3])
  groups.get(ab).clear()
  t.equal(groups.get(another).size, 2)
  t.equal(peers(d).size, 3)
  t.equal(peers(a).size, 0)
  t.end()
})
