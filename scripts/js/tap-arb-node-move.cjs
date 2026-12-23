'use strict'

const t = require('tap')
const create = require('../vnpm-adapter/workspaces/arb-node-move.cjs')
const slot = require('../vnpm-adapter/workspaces/arb-node-slots.cjs')
const checked = []
const Move = create(fn => fn(), n => checked.push(n))
const root = (path, meta) => ({ realpath: path, path, inventory: new Set(), tops: new Set(), meta })
const node = (name, path, r, link = false) => {
  const n = Object.assign(new Move(), {
    name, path, realpath: path, root: r, children: new Map(), fsChildren: new Set(), linksIn: new Set(),
    [slot.parent]: null, [slot.fs]: null, [slot.reload] (key) { checked.push(key) },
  })
  if (link) {
    Object.defineProperty(n, 'isLink', { value: true })
  }
  return n
}

t.test('relocating subtrees updates old inventory and links', t => {
  const events = []
  const r = root('/r', { add: n => events.push(n.location), delete: path => events.push(path) })
  const x = node('x', '/r/x', r)
  const link = node('l', '/r/link', r, true)
  const y = node('y', '/r/x/lib/y', r)
  const z = node('z', '/r/x/node_modules/z', r)
  x.fsChildren.add(y)
  x.children.set('z', z)
  x.linksIn.add(link)
  x[slot.change]('/r/node_modules/@a/p')
  t.equal(x.name, '@a/p')
  t.equal(x.target, x)
  t.equal(link.realpath, x.path)
  t.equal(y.location, 'node_modules/@a/p/lib/y')
  t.equal(z.location, 'node_modules/@a/p/node_modules/z')
  t.strictSame(events, ['/r/x', '/r/link', 'link', '/r/x/lib/y', y.location,
    '/r/x/node_modules/z', z.location, x.location])
  link[slot.change]('/r/else')
  t.equal(link.realpath, x.path)
  t.throws(() => { y.target = x }, { path: y.path })
  t.throws(() => x[slot.change](null), TypeError)
  t.throws(() => z[slot.change](42), TypeError)
  x[slot.delist]()
  const broken = node('b', '/b', root('/b'))
  broken.root.inventory = { delete: () => false, values: () => [broken] }
  t.throws(() => broken[slot.delist](), { message: 'failed to delist' })
  t.end()
})

t.test('parent and filesystem parent transitions', t => {
  const r = root('/r')
  const x = node('x', '/r/a/x', r)
  const a = node('a', '/r/a', r)
  const b = node('b', '/r/b', r)
  const link = node('l', '/r', r, true)
  Object.defineProperty(link, 'target', { value: a })
  x.parent = null
  x.fsParent = null
  x.parent = x
  t.throws(() => { x.fsParent = x }, { message: 'setting node to its own fsParent' })
  t.throws(() => { x.fsParent = { realpath: x.realpath } }, { message: 'setting fsParent to same path' })
  t.throws(() => { x.fsParent = b }, { message: 'setting fsParent improperly' })
  x.fsParent = link
  x[slot.fs] = a
  x.fsParent = a
  x.fsParent = b
  t.equal(x.path, '/r/b/x')
  x[slot.fs] = b
  x.parent = link
  t.equal(x.path, '/r/a/node_modules/x')
  x[slot.parent] = a
  x.parent = a
  x.parent = b
  t.equal(x.path, '/r/b/node_modules/x')
  x.fsParent = b
  x[slot.parent] = b
  x.fsParent = { path: '/r', realpath: '/r', root: r }
  t.ok(checked.includes('x'))
  x[slot.fs] = a
  x.fsParent = null
  t.equal(x.root, null)
  x.root = r
  x[slot.parent] = a
  x.parent = null
  t.equal(x.root, null)
  t.end()
})

t.test('replacement path and target', t => {
  const r = root('/r')
  const x = node('x', '/r/a', r)
  const b = node('b', '/r/b', r)
  const link = node('x', '/r/l', r, true)
  Object.defineProperty(link, 'target', { value: b })
  link[slot.parent] = b
  b.children.set('x', link)
  const child = {}
  link.children.set('c', child)
  link.replaceWith(x)
  t.equal(child.parent, x)
  t.equal(b.root, null)
  t.equal(x.path, '/r/b/node_modules/x')
  b.root = r
  b.isRoot = true
  link.replace(b)
  t.equal(link.name, 'b')
  const parentless = node('p', '/r/p', r)
  x.replace(parentless)
  t.equal(x.name, 'p')
  t.equal(checked.at(-1), x)
  t.end()
})
