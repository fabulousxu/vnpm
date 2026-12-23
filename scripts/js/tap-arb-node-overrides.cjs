'use strict'

const t = require('tap')
const Node = require('../vnpm-adapter/workspaces/arb-node-overrides.cjs')
const Override = require('../vnpm-adapter/workspaces/arborist/lib/override-set.js')
const slot = require('../vnpm-adapter/workspaces/arb-node-slots.cjs')
const make = () => Object.assign(new Node(), {
  name: 'x', version: '1', location: 'p', edgesIn: new Set(), edgesOut: new Map(),
  children: new Map(), fsChildren: new Set(), root: {}, isProjectRoot: true,
})

t.test('incoming rule changes and forced reloads', t => {
  const set = new Override({ overrides: { x: '1', y: '2' } })
  const x = set.children.get('x')
  const y = set.children.get('y')
  const n = make()
  const events = []
  n.assertRootOverrides()
  t.notOk(n.overridden)
  const out = { name: 'x', spec: '1', rawSpec: '1', reload: flag => events.push(flag) }
  n.addEdgeOut(out)
  const a = { overrides: set }
  const b = { overrides: x, from: { overrides: set } }
  n.addEdgeIn({})
  n.addEdgeIn(a)
  t.notOk(n.overridden)
  n.addEdgeIn(b)
  t.ok(n.overridden)
  n.root.meta = { addEdge: e => events.push(e === b ? 'edge' : 'unknown') }
  n.addEdgeIn(b)
  t.strictSame(events, [true, true, 'edge'])
  t.notOk(n.updateOverridesEdgeInAdded(x))
  t.notOk(n.updateOverridesEdgeInAdded(set))
  t.notOk(n.updateOverridesEdgeInRemoved(set))
  t.notOk(n.updateOverridesEdgeInRemoved(x))
  n.deleteEdgeIn(b)
  t.equal(n.overrides, set)
  n.deleteEdgeIn(a)
  t.equal(n.overrides, undefined)
  n.deleteEdgeIn({})
  n.overrides = x
  n.edgesIn.clear()
  n.edgesIn.add({ overrides: x, from: { overrides: x } })
  t.notOk(n.overridden)
  n.edgesIn.add({ overrides: y })
  n.edgesIn.add({})
  n.edgesIn.add({ overrides: { name: 'x', value: 'other' } })
  t.notOk(n.overridden)
  n.addEdgeOut(out)
  n.assertRootOverrides()
  out.spec = '$var'
  n.assertRootOverrides()
  out.spec = '2'
  t.throws(() => n.assertRootOverrides(), { code: 'EOVERRIDE' })
  out.to = { updateOverridesEdgeInAdded: value => events.push(value) }
  n.recalculateOutEdgesOverrides()
  t.equal(events.at(-1), out.overrides)
  const other = new Override({ overrides: { x: '3' } })
  t.equal(n.updateOverridesEdgeInAdded(other), undefined)
  t.end()
})

t.test('reload traverses normal and filesystem descendants, including empty leaves', t => {
  const root = make()
  const child = make()
  root.fsChildren.add(child)
  child.children.set('leaf', make())
  child[slot.reload]('x')
  const to = { location: 'p/node_modules/x' }
  const flags = []
  child.edgesOut.set('x', { name: 'x', to, reload: hard => flags.push(hard) })
  child.resolve = () => to
  root[slot.reload]('x')
  t.strictSame(flags, [true])
  to.location = 'elsewhere'
  root[slot.reload]('x')
  t.strictSame(flags, [true])
  child.resolve = () => null
  root[slot.reload]('x')
  t.strictSame(flags, [true, true])
  t.end()
})
