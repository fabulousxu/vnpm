'use strict'

const t = require('tap')
const { join } = require('node:path')
const inspect = require('../vnpm-adapter/workspaces/arb-virtual-edges.cjs')
const cwd = process.cwd()

t.test('in-memory and ancient locks keep the existing flags', t => {
  t.equal(inspect({ loadedFromDisk: false, get ancientLockfile () { throw new Error('too early') } }), false)
  t.equal(inspect({ loadedFromDisk: true, ancientLockfile: true }), false)
  t.end()
})

const check = (manifest, entries, packages) => {
  const s = { loadedFromDisk: true, data: { packages: { '': manifest, ...packages } },
    get (name) { return this.data.packages[name] } }
  return inspect(s, { edgesOut: new Map(entries) }, cwd)
}

t.test('lock root categories, workspace paths, strict specs, short circuit and mutation', t => {
  const lock = {
    workspaces: ['folders/*'],
    dependencies: { a: '*', b: '2' },
    devDependencies: { c: '3' },
    optionalDependencies: { b: '4' },
    peerDependencies: { d: '5', e: '6' },
    peerDependenciesMeta: { d: { optional: true }, e: {}, f: { optional: true } },
  }
  const entries = [['a', { type: 'prod', spec: '*' }], ['b', { type: 'optional', spec: '4' }],
    ['c', { type: 'dev', spec: '3' }], ['d', { type: 'peerOptional', spec: '5' }],
    ['e', { type: 'peer', spec: '6' }], ['w', { type: 'workspace', spec: 'file:' + join(cwd, 'folders/w') }]]
  t.equal(check(lock, entries, { 'folders/w': {} }), false)
  t.same(lock.dependencies, { a: '*' })
  t.same(lock.peerDependencies, { e: '6' })
  t.equal(check({}, entries), true)
  const plain = { dependencies: { a: '1' } }
  t.equal(check(plain, []), true)
  t.equal(check(plain, [['a', { type: 'dev', get spec () { throw new Error('too late') } }]]), true)
  t.equal(check(plain, [['a', { type: 'prod', spec: 1 }]]), true)
  t.equal(check({ peerDependencies: { a: 'x' }, devDependencies: { a: 'x' } },
    [['a', { type: 'dev', spec: 'x' }]]), true)
  t.equal(check({}, []), false)
  t.end()
})
