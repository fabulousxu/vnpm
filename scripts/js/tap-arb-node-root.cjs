'use strict'

const t = require('tap')
const { inspect } = require('node:util')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')
const slot = require('../vnpm-adapter/workspaces/arb-node-slots.cjs')
const { create } = require('../vnpm-adapter/workspaces/arb-node-root.cjs')
const install = debug => {
  const root = create(debug, () => {})
  return Object.getOwnPropertyDescriptor(root.prototype, 'root').set
}
const checked = install(fn => fn())
const plain = install(() => {})
class Linked extends Node {
  get isLink () { return true }
  get target () { return this[slot.target] }
  [slot.load] () {}
}
const project = () => new Node({ path: '/p', pkg: { dependencies: { x: '*', z: '*' } } })

t.test('moving a family between projects', t => {
  const root = project()
  const v = new Node({ name: 'v', root })
  t.equal(v.root, root)
  const b = new Node({ path: '/b', children: [{ name: 'x' }], fsChildren: [{ path: '/b/lib' }] })
  const z = new Node({ name: 'z', parent: root })
  const y = new Node({ path: '/p/node_modules/x/node_modules/y', root: z })
  const f = new Node({ path: '/p/node_modules/x/sub', root })
  const x = new Node({ name: 'x', parent: root, pkg: { name: 'x', version: '1.2.3', dependencies: { z: '*' } } })
  t.equal(y.parent, x)
  t.equal(f.fsParent, x)
  t.equal(x.resolve('z'), z)
  t.equal(root.edgesOut.get('x').to, x)
  t.ok(x.satisfies('^1'))
  t.match(inspect(x), /ArboristNode/)
  t.equal(x.toJSON().name, 'x')
  x.parent = b
  t.equal(x.root, b)
  t.equal(f.root, b)
  t.equal(y.parent, x)
  t.equal(root.edgesOut.get('x').to, null)
  t.notOk(x.resolve('z'))
  x.root = b
  f.root = b
  t.equal(x.parent, b)
  t.equal(f.fsParent, x)
  f.root = null
  t.equal(f.root, f)
  const upper = new Node({ path: '/b/node_modules/X', root: b })
  t.equal(x.root, x)
  t.equal(b.resolve('x'), upper)
  t.end()
})

t.test('incoming links and displaced children', t => {
  const root = project()
  const child = new Node({ path: '/p/node_modules/x/node_modules/y', root })
  const tar = new Node({ path: '/p/data', root })
  const link = new Linked({ name: 'x', parent: root, realpath: tar.path })
  t.equal(child.root, child)
  t.equal(link.target, tar)
  t.ok(tar.linksIn.has(link))
  tar.root = null
  t.equal(link.target, null)
  tar.root = root
  t.equal(link.target, tar)
  const next = new Node({ path: '/other' })
  link.parent = next
  t.equal(tar.root, next)
  t.equal(link.target, tar)
  t.throws(() => new Node({ path: link.path + '/inside', root: next }),
    { message: 'assigning parentage to link', parent: link.path })
  t.end()
})

t.test('partial and inconsistent inventories give the original diagnostics', t => {
  const root = project()
  const x = new Node({ path: '/p/lib' })
  const other = new Node({ path: '/else' })
  root.inventory.query = () => [other]
  t.throws(() => checked.call(x, root), { message: 'inventory contains node from other root' })
  const r = project()
  r.inventory.query = () => [{ root: r, isLink: false }]
  const y = new Node({ path: '/p/next' })
  t.throws(() => checked.call(y, r), { message: 'duplicate node in root setter', root: '/p' })
  const r2 = project()
  const child = new Node({ path: '/' })
  plain.call(child, r2)
  t.equal(child.root, r2)
  const link = new Linked({ name: 'link', realpath: '/t', path: '/p/link' })
  const fake = { linksIn: new Set([link]), root: link, [slot.delist] () { this.removed = true } }
  link[slot.target] = fake
  plain.call(link, null)
  t.ok(fake.removed)
  t.equal(link.target, null)
  t.end()
})

t.test('late parents, direct targets and local edges', t => {
  const root = project()
  const loose = new Node({ path: '/q/lib', root })
  t.equal(loose.fsParent, null)
  const parent = new Node({ path: '/q', root })
  t.equal(loose.fsParent, parent)
  const direct = new Linked({ path: '/p/direct', realpath: parent.path, root })
  t.equal(direct.target, parent)
  t.equal(direct.parent, null)
  const nested = new Node({ path: '/p/direct/nested' })
  plain.call(nested, root)
  t.equal(nested.fsParent, root)
  const child = new Node({ name: 'z', parent: root })
  const x = new Node({ name: 'x', parent: root, pkg: { dependencies: { z: '*' } } })
  const edge = x.edgesOut.get('z')
  t.equal(edge.to, child)
  x.root = root
  t.equal(edge.to, child)
  t.equal(x.edgesOut.get('z'), edge)
  t.end()
})
