'use strict'

const t = require('tap')
const fs = require('node:fs')
const tar = require('tar')
const { resolve } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const extract = require('../vnpm-adapter/workspaces/arb-reify-extract.cjs')

const sample = t => {
  const pkg = { name: 'demo', version: '1.0.0', bundleDependencies: ['child'] }
  const path = t.testdir({
    package: { 'package.json': JSON.stringify(pkg), lib: { js: 'new' },
      node_modules: { child: { dep: 'contents' } } },
    node_modules: {
      '.bin': { one: 'old', other: 'retained' },
      demo: { 'package.json': JSON.stringify({ name: 'demo', bin: { one: 'bin.js' } }),
        old: { marker: 'remove' }, node_modules: { keep: { marker: 'preserve' } } },
    },
  })
  const cache = resolve(path, 'cache')
  const dest = resolve(path, 'node_modules/demo')
  const file = resolve(path, 'demo.tgz')
  tar.c({ file, cwd: path, gzip: true, sync: true }, ['package'])
  const opts = { cache, offline: true, preferOnline: true, ignoreScripts: true }
  return { path, spec: 'demo@file:' + file, dest, opts }
}

t.test('merge a verified archive without replacing other dependencies', async t => {
  const { path, spec, dest, opts } = sample(t)
  const file = rel => resolve(dest, rel)
  const read = rel => fs.readFileSync(file(rel), 'utf8')
  fs.mkdirSync(resolve(dest, 'lib'))
  fs.writeFileSync(resolve(dest, 'lib/old'), 'discard')
  const result = await extract({ path }, spec, dest, opts)
  t.notOk(fs.existsSync(resolve(dest, 'lib/old')))
  t.equal(result.resolved, resolve(path, 'demo.tgz'))
  t.equal(read('lib/js'), 'new')
  t.equal(read('node_modules/child/dep'), 'contents')
  t.equal(read('node_modules/keep/marker'), 'preserve')
  t.notOk(fs.existsSync(file('old')))
  t.notOk(fs.existsSync(file('../.bin/one')))
  t.equal(read('../.bin/other'), 'retained')
  t.same(fs.readdirSync(resolve(opts.cache, 'tmp')), [])
  await t.rejects(extract({ path }, spec, resolve(path, 'package'), opts), { code: 'EUNSAFEPATH' })
  await t.rejects(extract({ path }, spec, dest, { ...opts, cache: dest }), { code: 'EUNSAFEPATH' })
})

t.test('source failure happens before cleanup and a staged hard link is rejected', async t => {
  const { path, spec, dest, opts } = sample(t)
  await t.rejects(extract({ path }, spec, dest, { ...opts, allowFile: 'none' }), { code: 'EALLOWFILE' })
  t.equal(fs.readFileSync(resolve(dest, 'old/marker'), 'utf8'), 'remove')
  t.notOk(fs.existsSync(opts.cache))
  const fake = inject('arb-reify-extract.cjs', {
    'arb-ideal-extract.cjs': {
      withTmp: (cache, options, visit) => {
        const source = resolve(path, 'controlled')
        fs.mkdirSync(source)
        fs.linkSync(resolve(path, 'package/lib/js'), resolve(source, 'linked'))
        return visit(source)
      },
      extract: async () => ({}),
    },
  })
  await t.rejects(fake({ path }, spec, dest, opts), { code: 'EPACKUNSAFE' })
  t.notOk(fs.existsSync(resolve(dest, 'linked')))
  t.equal(fs.readFileSync(resolve(dest, 'old/marker'), 'utf8'), 'remove')
  t.equal(fs.readFileSync(resolve(path, 'package/lib/js'), 'utf8'), 'new')
})

t.test('preserve sparse directories and refuse an occupied package file', async t => {
  const { path, spec, dest, opts } = sample(t)
  const dir = resolve(dest, 'node_modules/child')
  fs.mkdirSync(dir, { mode: 0o750 })
  fs.writeFileSync(resolve(dir, 'dep'), 'prior')
  const mode = fs.statSync(dir).mode
  await t.rejects(extract({ path }, spec, dest, opts), { code: 'EEXIST' })
  t.equal(fs.statSync(dir).mode, mode)
  t.equal(fs.readFileSync(resolve(dest, 'old/marker'), 'utf8'), 'remove')
  t.equal(fs.readFileSync(resolve(dest, '../.bin/one'), 'utf8'), 'old')
  t.notOk(fs.existsSync(resolve(dest, 'lib')))
  t.equal(fs.readFileSync(resolve(dir, 'dep'), 'utf8'), 'prior')
  t.same(fs.readdirSync(resolve(opts.cache, 'tmp')), [])
})

t.test('preflight error leaves both the package and the shim directory untouched', async t => {
  const { path, spec, dest, opts } = sample(t)
  const stale = Object.assign(new Error('changed'), { code: 'ESTALE' })
  const fail = inject('arb-reify-extract.cjs', {
    'arb-reify-path.cjs': { parent: async () => { throw stale } },
  })
  t.equal(await fail({ path }, spec, dest, opts).catch(e => e), stale)
  const shim = resolve(dest, '../.bin/one')
  fs.unlinkSync(shim)
  fs.mkdirSync(shim)
  fs.writeFileSync(resolve(shim, 'keep'), 'retain')
  await t.rejects(extract({ path }, spec, dest, opts), { code: 'EISDIR', path: shim })
  t.equal(fs.readFileSync(resolve(shim, 'keep'), 'utf8'), 'retain')
  t.equal(fs.readFileSync(resolve(dest, 'old/marker'), 'utf8'), 'remove')
  t.same(fs.readdirSync(resolve(opts.cache, 'tmp')), [])
})

t.test('a shared project cache keeps each cache subtree separate', async t => {
  const { path, spec, dest, opts } = sample(t)
  const shared = { ...opts, cache: path }
  const before = fs.readdirSync(path)
  for (const name of ['tmp', 'content-v2', 'index-v5']) {
    const target = resolve(path, name, 'node_modules/demo')
    await t.rejects(extract({ path }, spec, target, shared), { code: 'EUNSAFEPATH' })
    t.same(fs.readdirSync(path), before)
  }
  await extract({ path }, spec, dest, shared)
  t.equal(fs.readFileSync(resolve(dest, 'lib/js'), 'utf8'), 'new')
  t.equal(fs.readFileSync(resolve(dest, 'node_modules/keep/marker'), 'utf8'), 'preserve')
  t.same(fs.readdirSync(resolve(path, 'tmp')), [])
})
