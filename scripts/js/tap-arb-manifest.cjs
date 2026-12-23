'use strict'

const t = require('tap')
const { join } = require('node:path')
const { normalize } = require('../vnpm-adapter/workspaces/arb-manifest.cjs')

t.test('normalize manifest without package hooks', async t => {
  const dirs = t.testdir({
    ordinary: { 'package.json': JSON.stringify({ name: '@org/p', version: '1.2.3', bin: ['tool', 'dir/tool'],
      scripts: ['text', false], _old: true }, null, 4) },
    bins: { 'package.json': '{"directories":{"bin":"src"}}', src: { a: '', '.ignore': '' } },
    broken: { 'package.json': '{broken' },
    falsy: { 'package.json': 'false' },
    other: { 'package.json': 'true' },
    array: { 'package.json': '[]' },
    invalid: { 'package.json': '{"directories":{"bin":1}}' },
    just: { 'package.json': '{}' },
  })
  const load = name => normalize(join(dirs, name)).then(pkg => pkg.content)
  const pkg = await load('ordinary')
  t.equal(pkg._old, undefined)
  t.equal(pkg._id, '@org/p@1.2.3')
  t.same(pkg.bin, { tool: 'dir/tool' })
  t.equal(pkg[Symbol.for('indent')], '    ')
  t.equal(pkg.scripts.length, 2)
  t.equal(1 in pkg.scripts, false)
  t.equal(pkg.scripts[0], 'text')
  t.same((await load('bins')).bin, { a: 'src/a' })
  t.ok(Array.isArray(await load('array')))
  t.same(Object.keys(await load('just')), [])
  await t.rejects(load('falsy'), /Can not normalize/)
  await t.rejects(load('other'), { name: 'TypeError' })
  await t.rejects(load('invalid'), /ref.replace/)
  await t.rejects(load('broken'), { code: 'EJSONPARSE' })
  await t.rejects(load('absent'), { code: 'ENOENT' })
  const failure = Object.assign(new Error('channel closed'), { code: 'EAPIPROCESS' })
  const mocked = t.mock('../vnpm-adapter/workspaces/arb-manifest.cjs', {
    '../vnpm-adapter/workspaces/arb-lock-document.cjs': { parse: () => { throw failure } },
  })
  await t.rejects(mocked.normalize(join(dirs, 'ordinary')), failure)
})
