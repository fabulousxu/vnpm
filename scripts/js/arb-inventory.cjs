'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
process.env.ARBORIST_DEBUG = '1'
const Native = require('../../workspaces/arborist/lib/inventory.js')
const { callSync } = require('../../workspaces/bridge.cjs')

const view = (inv, refs) => [
  inv.primaryKey, inv.indexes, Array.from(inv.keys()),
  Array.from(inv.values(), node => refs.indexOf(node)),
  refs.map(node => inv.has(node)),
  inv.indexes.map(key => [key, Array.from(inv.query(key), val => [
    val, Array.from(inv.query(key, val), node => refs.indexOf(node)),
    inv.query(key, val) === inv.query(key, val),
  ])]),
]

const tests = async (compare, protect) => {
  const runCase = async fn => {
    const { state } = await compare(fn)
    assert.equal(state.error, undefined)
  }
  // Use original getters in the native JS realm, keeping undefined,
  // falsy and inherited values distinct from absent fields.
  const values = [false, 0, '', undefined, null, 'MIT', { type: 'BSD', url: 'x' }, [1], {}, NaN]
  for (const key of ['name', 'license', 'funding', 'realpath', 'packageName']) {
    for (const v of values) {
      for (const own of [true, false, null]) {
        for (const remove of ['delete', 'replace', 'clear']) {
          await runCase((Class, effects) => {
            const inv = new Class([['discard', {}]])
            const pkg = { [key]: v, licence: 'ISC', licenses: ['MIT'], licences: ['BSD'] }
            const proto = {}
            const node = Object.assign(Object.create(proto), { location: 'a' })
            if (own !== null) {
              Object.defineProperty(own ? node : proto, key, {
                get () { effects.push(key); return v },
              })
            }
            Object.defineProperty(node, 'package', {
              get () { effects.push('pkg'); return pkg },
            })
            const b = { location: 'b', name: 'b', package: { ...pkg } }
            const c = { location: 'a', package: { licenses: [], licences: ['NO'] } }
            const refs = [node, b, c]
            inv.add(node)
            inv.add(b)
            inv.add(node)
            const before = view(inv, refs)
            const removed = remove === 'delete' ? inv.delete(node)
              : remove === 'replace' ? inv.add(c) : inv.clear()
            const snapshot = view(inv, refs)
            inv.add(node)
            inv.delete(c)
            return [before, removed, snapshot, view(inv, refs)]
          })
        }
      }
    }
  }
  for (const licenses of [null, undefined, [], [{ type: 'MIT' }], [false], 'x']) {
    for (const licences of [null, ['BSD', 'x'], [], [{ type: 'ISC' }]]) {
      for (const license of [false, 'MIT', null, undefined]) {
        await runCase((Class, effects) => {
          const pkg = new Proxy({ license, licenses, licences }, {
            get (p, k) { effects.push(k); return p[k] },
          })
          const item = { location: 'x', get package () { effects.push('pkg'); return pkg } }
          const inv = new Class()
          inv.add(item)
          const index = view(inv, [item])
          const before = inv.query('license', 'MIT')
          inv.delete(item)
          return [index, view(inv, [item]), before.has(item)]
        })
      }
    }
  }
  for (const role of ['root', 'root.root', 'foreign', 'missing', 'self', 'absent']) {
    const { state } = await compare((Class, effects) => {
      const root = { location: '', path: '/a', root: { path: '/b' } }
      const node = { path: '/c', location: 'c' }
      node.root = { root, 'root.root': root.root, foreign: { path: '/e' }, self: node }[role]
      const inv = new Class()
      if (role !== 'absent') {
        inv.add(root)
      }
      try {
        inv.add(node)
      } finally {
        effects.push([inv.get('') === root, inv.has(node), inv.size])
      }
      return inv.has(node)
    })
    assert.equal(!!state.error, ['foreign', 'missing', 'self'].includes(role))
  }
  await runCase(Class => {
    const inv = new Class()
    const id = Symbol('id')
    const node = { location: id, name: id, realpath: {}, packageName: NaN }
    const peer = { location: {}, name: 'n' }
    inv.add(node)
    inv.add(peer)
    assert.equal(inv.get(id), node)
    assert.equal(inv.query('name', id).has(node), true)
    assert.equal(inv.query('realpath', node.realpath).has(node), true)
    assert.equal(inv.query('packageName', NaN).has(node), true)
    const names = inv.query('name', id)
    names.delete(node)
    assert.equal(inv.query('name', id).size, 0)
    assert.equal(inv.has(node), true)
    const it = inv.filter(n => n !== peer)
    assert.equal(it.next().value, node)
    const third = { location: 'a' }
    inv.add(third)
    return [it.next().value === third, it.next().done, inv.indexes.pop(), inv.indexes]
  })
  for (const fn of [
    inv => inv.set('x', {}), inv => inv.has(null), inv => inv.add(undefined),
    inv => inv.query('missing'), inv => inv.query('missing', 2),
    inv => inv.add({ get license () { throw new RangeError('stop') }, location: 'x' }),
  ]) {
    const { state } = await compare((Class, effects) => {
      const inv = new Class()
      try {
        return fn(inv)
      } finally {
        effects.push([inv.size, inv.has(inv.get('x') || {})])
      }
    })
    assert.ok(state.error)
  }
  for (const payload of [false, 'name', [], 1, {}]) {
    const result = await protect(() => callSync('arb.inventory', payload))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-inventory', 'inventory', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
