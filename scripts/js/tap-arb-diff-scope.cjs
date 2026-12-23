'use strict'

const t = require('tap')
const { scope, accepts } = require('../vnpm-adapter/workspaces/arb-diff-scope.cjs')

t.test('filtered diff includes roots, link targets, dependencies and extraneous siblings', t => {
  const make = (id, location, root) => {
    const e = { id, location, children: new Map(), inventory: new Map(), edgesOut: new Map() }
    e.root = root || e
    e.target = e
    e.root.inventory.set(location, e)
    return e
  }
  const old = make('old', '')
  const fresh = make('new', '')
  const a = make('a', 'a', old)
  const b = make('b', 'a', fresh)
  const x = make('x', 'x', old)
  const y = make('y', 'y', fresh)
  const extra = make('more', 'more', old)
  extra.extraneous = true
  const ref = make('link', 'z', fresh)
  ref.isLink = true
  ref.target = b
  fresh.edgesOut.set('z', { to: ref }).set('absent', {})
  old.edgesOut.set('a', { to: a })
  a.edgesOut.set('x', { to: x })
  b.edgesOut.set('y', { to: y }).set('back', { to: ref })
  a.children.set('extra', extra).set('x', x)
  const ids = nodes => [...scope(old, fresh, nodes)].map(e => e.id)
  t.strictSame(ids([]), [])
  t.strictSame(ids([b]), ['new', 'old', 'link', 'b', 'x', 'y', 'more'])
  t.strictSame(ids([a]), ['old', 'new', 'a', 'x', 'link', 'b', 'y', 'more'])
  t.strictSame(ids([x]), ['old', 'new', 'x'])
  t.throws(() => ids([make('foreign', '')]), { message: 'invalid filterNode: outside idealTree/actualTree' })
  const selected = scope(old, fresh, [x])
  t.equal(accepts(new Set(), a, b), true)
  t.equal(accepts(selected, a, b), false)
  t.equal(accepts(selected, x, b), true)
  t.equal(accepts(selected, a, x), true)
  t.end()
})
