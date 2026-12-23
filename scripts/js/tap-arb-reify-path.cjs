'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const { directoryAt } = require('../vnpm-adapter/workspaces/arb-reify-path.cjs')
const rename = Symbol.for('renamePath')

t.test('replace a retired directory and preserve literal link text', async t => {
  const path = t.testdir({ node_modules: { a: { old: '1' }, b: { new: '2' } } })
  const arb = new Arborist({ path, offline: true })
  const from = resolve(path, 'node_modules/a')
  const to = resolve(path, 'node_modules/b')
  fs.symlinkSync('../other', resolve(from, 'link'))
  t.equal(await arb[rename](from, to), undefined)
  t.notOk(fs.existsSync(from))
  t.notOk(fs.existsSync(resolve(to, 'new')))
  t.equal(fs.readlinkSync(resolve(to, 'link')), '../other')
  t.equal(fs.readFileSync(resolve(to, 'old'), 'utf8'), '1')
  const made = resolve(path, 'ws/node_modules')
  t.equal(await directoryAt(resolve(made, 'x'), true, (_, dir) => dir), resolve(path, 'ws'))
  t.equal(await directoryAt(resolve(made, 'x'), true, (_, dir) => dir), undefined)
  const next = resolve(made, '@scope/dep')
  t.equal(await arb[rename](from, next), null)
  t.ok(fs.statSync(resolve(made, '@scope')).isDirectory())
  t.equal(await arb[rename](resolve(made, 'absent/parent'), next), null)
})

t.test('preserve public file names and do not move through directory links', async t => {
  const path = t.testdir({ node_modules: { from: 'data', dir: {} }, out: {} })
  const arb = new Arborist({ path, offline: true })
  const from = resolve(path, 'node_modules/from')
  const to = resolve(path, 'node_modules/dir')
  await t.rejects(arb[rename]('', to), TypeError)
  await t.rejects(arb[rename](from, ''), TypeError)
  const failure = await arb[rename](from, to).catch(e => e)
  t.equal(failure.code, 'EISDIR')
  t.equal(failure.path, from)
  t.equal(failure.dest, to)
  t.match(failure.message, from)
  t.match(failure.message, to)
  fs.symlinkSync('../out', resolve(path, 'node_modules/link'))
  await t.rejects(arb[rename](from, resolve(path, 'node_modules/link/extra')), { code: 'EUNSAFEPATH' })
  await t.rejects(arb[rename](from, resolve(path, 'out/extra')), { code: 'EUNSAFEPATH' })
  t.equal(fs.readFileSync(from, 'utf8'), 'data')
  t.same(fs.readdirSync(resolve(path, 'out')), [])
})

t.test('surface removal failure and never recursively replace twice', async t => {
  const path = t.testdir({ node_modules: { from: 'data' } })
  const arb = new Arborist({ path, offline: true })
  const from = resolve(path, 'node_modules/from')
  const to = resolve(path, 'node_modules/to')
  const collision = Object.assign(new Error('collision'), { code: 'EEXIST' })
  const busy = new Error('busy')
  let count = 0
  const test = remove => inject('arb-reify-path.cjs', {
    'node:fs/promises': { rename: async () => { count++; throw collision }, rm: remove },
  }).move(arb, from, to, false).catch(e => e)
  t.equal(await test(async () => { throw busy }), busy)
  t.equal(count, 1)
  t.equal(await test(async () => {}), collision)
  t.equal(count, 3)
})

t.test('only the winner of a concurrent mkdir registers the shared parent', async t => {
  const path = t.testdir()
  const first = resolve(path, 'node_modules')
  const registered = []
  const walk = () => directoryAt(first, true, (_, made) => made, root => registered.push(root))
  const results = await Promise.all(Array.from({ length: 16 }, walk))
  t.strictSame(registered, [first])
  t.equal(results.filter(name => name === first).length, 1)
  t.equal(results.filter(name => name === undefined).length, 15)
  t.ok(fs.statSync(first).isDirectory())
})

t.test('an EEXIST race may continue only through a directory', async t => {
  const path = t.testdir({ keep: { file: 'data' } })
  const { mkdir } = require('node:fs/promises')
  const mark = []
  const trial = make => inject('arb-reify-path.cjs', {
    'node:fs/promises': { mkdir: async name => {
      make(name)
      return mkdir(name)
    } },
  }).directoryAt(resolve(path, 'node_modules'), true, (_, made) => made, root => mark.push(root))
  const collision = make => t.rejects(trial(make), { code: 'EUNSAFEPATH' })
  await collision(name => fs.symlinkSync('keep', name))
  const slot = resolve(path, 'node_modules')
  t.equal(fs.readlinkSync(slot), 'keep')
  t.equal(fs.readFileSync(resolve(path, 'keep/file'), 'utf8'), 'data')
  fs.unlinkSync(slot)
  await collision(name => fs.writeFileSync(name, 'other'))
  t.equal(fs.readFileSync(slot, 'utf8'), 'other')
  fs.unlinkSync(slot)
  t.equal(await trial(name => fs.mkdirSync(name)), undefined)
  t.strictSame(mark, [])
})

t.test('creation errors preserve identity and report the public directory name', async t => {
  const path = t.testdir()
  const next = resolve(path, '$1')
  const failure = Object.assign(new Error(), { code: 'EACCES' })
  const verify = error => inject('arb-reify-path.cjs', {
    'node:fs/promises': { mkdir: async name => {
      if (error === failure) {
        error.path = name
        error.message = 'denied ' + name
      }
      throw error
    } },
  }).directoryAt(next, true, () => t.fail('unexpected directory')).catch(cause => cause)
  t.equal(await verify(failure), failure)
  t.equal(failure.path, next)
  t.equal(failure.message, 'denied ' + next)
  const other = new Error('failed')
  t.equal(await verify(other), other)
  t.strictSame(fs.readdirSync(path), [])
})
