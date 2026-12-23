'use strict'

const t = require('tap')
const Bundle = require('../vnpm-adapter/workspaces/arb-node-bundle.cjs')
const slot = require('../vnpm-adapter/workspaces/arb-node-slots.cjs')

t.test('parent first, then nearest bundled consumer, shared marks across cycles', t => {
  const node = (name, parent, list) => Object.assign(new Bundle(), {
    name, [slot.parent]: parent, root: parent?.root || parent,
    package: { bundleDependencies: list }, edgesIn: new Set(),
  })
  const root = node('root', null, ['a'])
  const a = node('a', root)
  const b = node('b', root)
  const c = node('c', a)
  const d = node('d', root, ['nested'])
  const nested = node('nested', d)
  t.equal(root.getBundler(), null)
  t.equal(a.getBundler(), root)
  t.equal(c.getBundler(), root)
  t.ok(nested.inDepBundle)
  t.ok(a.inBundle)
  t.notOk(a.inDepBundle)
  t.notOk(b.inBundle)
  b.edgesIn.add({ from: b })
  b.edgesIn.add({ from: nested })
  t.notOk(b.inDepBundle)
  b.edgesIn.add({ from: a })
  const seen = []
  t.equal(b.getBundler(seen), root)
  t.strictSame(seen.map(n => n.name), ['b', 'root', 'nested', 'd', 'a'])
  t.equal(b.getBundler(seen), null)
  t.end()
})
