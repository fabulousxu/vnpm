'use strict'

const t = require('tap')
const Inventory = require('../vnpm-adapter/workspaces/arborist/lib/inventory.js')

t.test('live aliases and asymmetric secondary deletion', async t => {
  const inv = new Inventory()
  const item = { location: 'a', name: 'x', package: { licence: 'MIT', funding: { url: 'foo' } } }
  inv.add(item)
  const old = inv.query('license', 'MIT')
  t.equal(old, inv.query('license', 'MIT'))
  t.equal(inv.delete(item), undefined)
  t.equal(inv.size, 0)
  t.notOk(inv.has(item))
  t.equal(old, inv.query('license', 'MIT'))
  t.ok(old.has(item))
  t.ok(inv.query('funding', 'foo').has(item))
  t.notOk(inv.query('name', 'x').has(item))
  t.throws(() => inv.query('other', 0), TypeError)
  t.throws(() => inv.query('other'), TypeError)
  t.not(inv.query('name', 'missing'), inv.query('name', 'missing'))
})

t.test('package access and membership remain separate', async t => {
  const inv = new Inventory()
  const proto = { realpath: '/r' }
  const node = Object.assign(Object.create(proto), {
    location: '1', name: false, license: null, package: { name: 'x', license: 'ISC' },
  })
  inv.add(node)
  inv.add({ location: '2', package: { licenses: [], licences: ['BSD'] } })
  t.ok(inv.query('name', false).has(node))
  t.ok(inv.query('realpath', '/r').has(node))
  t.strictSame([...inv.query('license')], [null, undefined])
  t.strictSame(inv.indexes, ['name', 'license', 'funding', 'realpath', 'packageName'])
  t.equal(inv.query('license', null, false).next().value, null)
  inv.clear()
  t.equal(inv.size, 0)
  t.ok(inv.query('name', false).has(node))
})
