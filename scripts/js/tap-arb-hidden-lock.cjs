'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const { mkdirSync, symlinkSync, writeFileSync, utimesSync } = require('node:fs')
const validate = require('../vnpm-adapter/workspaces/arb-hidden-lock.cjs')

t.test('store, links and top-level packages', async t => {
  const root = t.testdir()
  const lock = resolve(root, 'node_modules/.package-lock.json')
  const store = 'node_modules/.store/p@1/node_modules/p'
  for (const loc of ['node_modules/real', 'packages/a/node_modules', 'packages/b', store]) {
    mkdirSync(resolve(root, loc), { recursive: true })
  }
  const entries = { 'packages/a': {}, 'node_modules/real': {}, 'packages/b': {},
    'node_modules/a': { link: true, resolved: 'packages\\a' }, [store]: {} }
  symlinkSync('../packages/a', resolve(root, 'node_modules/a'))
  symlinkSync('..', resolve(root, 'packages/a/node_modules/self'))
  symlinkSync('../missing', resolve(root, 'node_modules/absent'))
  writeFileSync(lock, '{}')
  const stamp = 2000000000
  utimesSync(lock, stamp, stamp)
  await t.resolves(validate(root, lock, entries))
  await t.rejects(validate(root, lock, { ...entries, 'node_modules/no': {} }),
    { message: 'missing from node_modules: node_modules/no' })
  const real = resolve(root, 'node_modules/real')
  utimesSync(real, stamp, stamp + 1)
  await t.rejects(validate(root, lock, entries), { message: 'out of date, updated: node_modules/real' })
  utimesSync(real, stamp, stamp)
  delete entries['node_modules/real']
  await t.rejects(validate(root, lock, entries), { message: 'missing from lockfile: node_modules/real' })
})
