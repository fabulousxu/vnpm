'use strict'

const t = require('tap')
const { initialize, normalize, NodeData, prepare } = require('../vnpm-adapter/workspaces/arb-node-data.cjs')
const slot = require('../vnpm-adapter/workspaces/arb-node-slots.cjs')
class Part extends NodeData {
  constructor (opts, isLink) {
    super()
    this.isLink = isLink
    const { root } = initialize(this, opts)
    slot.roots.set(this, root || this)
  }

  get package () { return this[slot.pkg] }
}

t.test('synchronous package normalization keeps aliases and private fields', t => {
  const d = { a: '1', b: '2' }
  const scripts = { a: './node_modules/.bin/run', b: 2 }
  const p = { name: 'a', version: '1', bundledDependencies: true, _private: true, overrides: {},
    dependencies: d, optionalDependencies: { a: '*' }, scripts, funding: 's', bin: 'main' }
  t.equal(normalize(p), p)
  t.strictSame(p, { name: 'a', version: '1', _id: 'a@1', _private: true, bundleDependencies: ['a', 'b'],
    dependencies: { b: '2' }, optionalDependencies: { a: '*' }, scripts: { a: './node_modules/.bin/run' },
    funding: { url: 's' }, bin: 'main' })
  t.equal(p.scripts, scripts)
  t.equal(p.dependencies, d)
  t.strictSame(normalize({ bundleDependencies: false, scripts: 3 }), { bundleDependencies: [] })
  t.strictSame(normalize({ bundleDependencies: true }), { bundleDependencies: [] })
  t.strictSame(normalize({ bundleDependencies: { y: 1 } }), { bundleDependencies: ['y'] })
  t.strictSame(normalize({ bundleDependencies: 1, dependencies: {}, optionalDependencies: {} }),
    { optionalDependencies: {} })
  t.end()
})

t.test('link cleanup happens only with complete paths', t => {
  const link = {}
  const root = new Part({ path: '/p', linksIn: [link] })
  const n = new Part({ name: 'n', linksIn: [link] })
  t.notOk(prepare(n, root))
  t.ok(n.linksIn.has(link))
  t.ok(prepare(root, root))
  t.equal(root.linksIn.size, 0)
  t.equal(link[slot.target], null)
  t.end()
})

t.test('node data before attachment', t => {
  const added = []
  const meta = { add: node => added.push(node) }
  const data = { name: 'example', _resolved: 'file:/w', _integrity: 'abc', overrides: { x: '2' } }
  const n = new Part({ path: '/r/@org/y', pkg: data, global: true, loadOverrides: true, meta,
    linksIn: ['link'], patched: true, error: 'bad' })
  t.equal(n.name, '@org/y')
  t.equal(n.resolved, 'file:/w')
  t.equal(n.integrity, 'abc')
  t.equal(n.overrides.children.get('x').value, '2')
  t.equal(n.meta, meta)
  t.equal(added[0], n)
  const ref = new Part({ sourceReference: n, overrides: n.overrides, realpath: '/p', dummy: true, root: n }, true)
  t.equal(ref.package, data)
  t.equal(ref.overrides, n.overrides)
  t.equal(ref.global, true)
  t.equal(ref.realpath, '/p')
  t.equal(ref.extraneous, false)
  t.equal(ref.dummy, true)
  t.equal(new Part({ realpath: '/a', resolved: 'b', integrity: 'd' }).name, 'a')
  t.equal(new Part({ path: '/', loadOverrides: true }).name, null)
  t.equal(new Part({ name: 'x', pkg: { _resolved: 'file:/a', _where: '/p' } }).resolved, null)
  t.equal(new Part({ pkg: { name: '/' } }).name, '/')
  t.throws(() => new Part({}), TypeError)
  t.end()
})
