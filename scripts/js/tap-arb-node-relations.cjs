'use strict'

const t = require('tap')
const Source = class {
  constructor ({ path }) {
    this.path = this.realpath = path
    this.edgesOut = new Map()
    this.errors = []
  }
  resolve () { return null }
  addEdgeOut (e) { this.edgesOut.set(e.name, e) }
}
const C = require('../vnpm-adapter/workspaces/arb-node-relations.cjs')(Source)
const node = (opts = {}) => Object.assign(new C(), {
  name: 'x', packageName: 'x', version: '1.2.3', root: { realpath: '/p' },
  edgesIn: new Set(), edgesOut: new Map(), ...opts,
})
t.test('matching content, identity and selectors', t => {
  const x = node()
  const y = node()
  t.ok(x.matches(x))
  t.notOk(x.matches(node({ name: 'y' })))
  t.ok(x.matches(y))
  t.equal(x.matches(node({ version: '' })), '')
  t.ok(node({ isProjectRoot: true, path: 'r' }).matches(node({ isProjectRoot: true, path: 'r' })))
  t.notOk(node({ integrity: 'a' }).matches(node({ integrity: 'b' })))
  t.ok(node({ resolved: 'a' }).matches(node({ resolved: 'a' })))
  t.ok(node({ isLink: true, target: x }).matches(node({ isLink: true, target: y })))
  t.equal(node({ isLink: true }).matches(y), undefined)
  t.ok(x.satisfies('x@^1'))
  t.notOk(x.satisfies('y@1'))
  t.notOk(x.satisfies('>=2'))
  t.end()
})

t.test('replacement with dependent and peer edges', t => {
  const x = node()
  const y = node()
  const edge = { from: node(), to: x, peer: true, valid: true, satisfiedBy: n => n === y }
  x.edgesIn.add(edge)
  t.ok(y.canReplace(x))
  t.notOk(x.canReplaceWith(node()))
  t.ok(x.canReplaceWith(node(), ['x']))
  t.notOk(x.canReplaceWith(node({ name: 'different' })))
  x.edgesOut.set('y', { from: x, to: y, valid: true })
  t.ok(x.canReplaceWith(y))
  x.overrides = {}
  t.notOk(x.canReplaceWith(y))
  y.overrides = { isEqual: other => other === x.overrides }
  t.ok(x.canReplaceWith(y))
  t.end()
})
t.test('deduping in parent chain', t => {
  const other = node({ version: '1.0.0' })
  const x = node({ resolveParent: { resolveParent: { resolve: () => other } } })
  t.ok(x.canDedupe())
  x.edgesIn.add({ from: node(), to: x, satisfiedBy: () => true })
  t.notOk(x.canDedupe())
  t.ok(x.canDedupe(false, true))
  other.version = '2.0.0'
  t.ok(x.canDedupe())
  other.version = null
  t.throws(() => x.canDedupe(), TypeError)
  other.version = 'bad'
  t.throws(() => x.canDedupe(), TypeError)
  t.ok(x.canDedupe(true))
  other.version = '1.0.0'
  x.version = 3
  t.throws(() => x.canDedupe(), { message: 'Invalid version. Must be a string. Got type "number".' })
  t.end()
})
