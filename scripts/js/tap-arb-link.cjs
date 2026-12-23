'use strict'

const t = require('tap')
const Link = require('../vnpm-adapter/workspaces/arborist/lib/link.js')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')

t.test('target identity, derived paths and empty children', t => {
  const root = new Node({ path: '/p' })
  const a = new Node({ path: '/p/a', root, pkg: { name: 'a', version: '1.0.0' } })
  const link = new Link({ name: 'x', target: a, isStoreLink: true, parent: root })
  t.equal(link.target, a)
  t.equal(link.package, a.package)
  t.equal(link.version, '1.0.0')
  t.equal(link.resolved, 'file:../a')
  t.ok(link.isStoreLink)
  link.children.set('x', a)
  t.equal(link.children.size, 0)
  link.target = a
  t.ok(a.linksIn.has(link))
  link.target = null
  t.notOk(a.linksIn.has(link))
  link.target = undefined
  t.equal(link.target, null)
  t.throws(() => new Link({}), TypeError)
  t.end()
})

t.test('walk targets once in cyclic and aliased override graphs', t => {
  const a = { edgesOut: new Map() }
  const b = { edgesOut: new Map() }
  const l = { isLink: true, target: a }
  a.edgesOut.set('b', { name: 'b', to: b })
  b.edgesOut.set('a', { name: 'a', to: l })
  b.edgesOut.set('missing', { name: 'missing' })
  const seen = []
  const overrides = { getEdgeRule: edge => { seen.push(edge.name); return { name: 'z' } } }
  a.updateOverridesEdgeInAdded = scope => seen.push(scope === overrides)
  const refresh = Link.prototype.recalculateOutEdgesOverrides
  refresh.call({ target: a, overrides })
  t.strictSame(seen, ['b', 'a', 'missing'])
  b.edgesOut.set('z', { name: 'z' })
  refresh.call({ target: l, overrides: undefined })
  refresh.call({ target: a, overrides })
  t.strictSame(seen, ['b', 'a', 'missing', 'b', 'a', 'missing', 'z', true])
  t.end()
})
