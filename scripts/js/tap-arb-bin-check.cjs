'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const { lstatSync, readFileSync, readlinkSync, symlinkSync } = require('node:fs')
const { check, directory, normalize } = require('../vnpm-adapter/workspaces/arb-bin-check.cjs')

t.test('only bin is normalized, keeping a circular manifest live', t => {
  const data = { name: '@team/tool', bin: 'bin/./tool' }
  data.self = data
  normalize(data)
  t.same(data.bin, { tool: 'bin/tool' })
  t.equal(data.self, data)
  data.bin = ['cmd/a', 'lib/b', 'other/a']
  normalize(data)
  t.same(data.bin, { a: 'other/a', b: 'lib/b' })
  data.bin = { 'a:b': 'x:y', 'd/': 'd/', empty: '.', numeric: 1 }
  normalize(data)
  t.same(data.bin, { b: 'x:y', d: 'd/' })
  for (const bin of [true, 'missing-name', false, {}, [], { 'x/.': 'ignored' }, { a: '/' }]) {
    const meta = { bin }
    normalize(meta)
    t.equal(Object.hasOwn(meta, 'bin'), false)
  }
  t.throws(() => normalize({ bin: ['a', 7] }), { code: 'ERR_INVALID_ARG_TYPE' })
  t.end()
})

t.test('local and global directories handle scoped aliases', async t => {
  const base = t.testdir({ bin: { existing: 'original' } })
  const arb = { options: {} }
  for (const pkg of ['alias', '@s/alias']) {
    const path = resolve(base, 'lib/node_modules', pkg)
    t.equal(directory(path, true), resolve(base, 'bin'))
    t.equal(directory(path, false), resolve(base, 'lib/node_modules/.bin'))
    const node = { path, globalTop: true, package: { name: '@scope/existing', bin: 'bin/tool' } }
    await t.rejects(check(arb, node), { code: 'EEXIST', path: resolve(base, 'bin/existing') })
    t.same(node.package.bin, { existing: 'bin/tool' })
    t.equal(readFileSync(resolve(base, 'bin/existing'), 'utf8'), 'original')
    await check(arb, { ...node, globalTop: false })
    await check({ options: { force: true } }, node)
    await check(arb, { ...node, package: {} })
  }
})

t.test('missing and package-owned targets are allowed without writes', async t => {
  const base = t.testdir({ bin: {} })
  const path = resolve(base, 'lib/node_modules/a')
  const arb = { options: {} }
  const node = { path, globalTop: true, package: { bin: { a: 'cli' } } }
  const target = resolve(base, 'bin/a')
  await check(arb, node)
  t.throws(() => lstatSync(target), { code: 'ENOENT' })
  symlinkSync('../lib/node_modules/A/old', target)
  await check(arb, node)
  t.equal(readlinkSync(target), '../lib/node_modules/A/old')
  symlinkSync(path, resolve(base, 'bin/same'))
  symlinkSync(path + '-other/file', resolve(base, 'bin/other'))
  node.package.bin = { same: 'cli' }
  await check(arb, node)
  node.package.bin.other = 'other'
  await t.rejects(check(arb, node), { code: 'EEXIST', path: resolve(base, 'bin/other') })
})
