'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const fs = require('node:fs')
const inject = require('./fixtures/vnpm-inject.cjs')
const { links, bins } = require('../vnpm-adapter/workspaces/arb-bin-links.cjs')
const setup = (dir, force = false) => {
  const arb = { options: { force }, [Symbol.for('trashList')]: new Set() }
  const item = (name, extra) => ({
    path: resolve(dir, 'lib/node_modules', name), depth: 1, location: name,
    package: { name: 'tool', bin: 'cli' }, ...extra,
  })
  return { arb, item }
}
const example = () => ({ lib: { node_modules: { a: { cli: 'a' }, b: { cli: 'b' } } } })

t.test('reserve in depth and locale order, omit trashed nodes and share optional handling', async t => {
  const dir = t.testdir(example())
  const { arb, item } = setup(dir)
  const a = item('a')
  const b = item('b')
  const c = item('c')
  const actions = []
  arb[Symbol.for('trashList')].add(c.path)
  arb[Symbol.for('handleOptionalFailure')] = (node, promise) => {
    actions.push(node.location)
    return promise
  }
  await bins(arb, { queues: { bin: [] } })
  await bins(arb, { queues: { bin: [b, c, a] }, handleOptionalFailure: true })
  t.same(actions, ['a', 'b'])
  const tool = resolve(dir, 'lib/node_modules/.bin/tool')
  t.equal(fs.readlinkSync(tool), '../a/cli')
  await bins(arb, { queues: { bin: [b] } })
  t.equal(fs.readFileSync(tool, 'utf8'), 'a')
})

t.test('missing sources retain priority and top-local nodes have no links', async t => {
  const dir = t.testdir(example())
  const { arb, item } = setup(dir)
  t.equal(await links(arb, item('a', { isTop: true })), undefined)
  t.same(await links(arb, item('a', { package: { bin: {} } })), [])
  t.same(await links(arb, item('c')), [false])
  t.same(await links(arb, item('b')), [false])
  t.notOk(fs.existsSync(resolve(dir, 'lib/node_modules/.bin')))
})

t.test('global existing target decisions', async t => {
  const dir = t.testdir({ ...example(), bin: { regular: 'kept' } })
  const { arb, item } = setup(dir)
  const target = key => resolve(dir, 'bin', key)
  const place = key => links(arb, item('a', { globalTop: true, package: { bin: { [key]: 'cli' } } }))
  for (const [key, value] of [['same', '../lib/node_modules/a/cli'], ['owned', '../lib/node_modules/a/old'],
    ['other', '../lib/node_modules/b/cli'], ['forced', '../lib/node_modules/b/cli']]) {
    fs.symlinkSync(value, target(key))
  }
  t.same(await place('same'), [false])
  t.same(await place('owned'), [null])
  t.equal(fs.readlinkSync(target('owned')), '../lib/node_modules/a/cli')
  await t.rejects(place('other'), { code: 'EEXIST', dest: target('other') })
  await t.rejects(place('regular'), { code: 'EEXIST', dest: target('regular') })
  t.equal(fs.readFileSync(target('regular'), 'utf8'), 'kept')
  arb.options.force = true
  await place('forced')
  t.equal(fs.readlinkSync(target('forced')), '../lib/node_modules/a/cli')
})

t.test('logical source, missing link, changed link and unrelated directory', async t => {
  const dir = t.testdir({ ...example(), bin: { tool: { keep: 'kept' } } })
  const { arb, item } = setup(dir, true)
  const source = item('a')
  const alias = item('alias', { isLink: true, target: source })
  fs.symlinkSync('a', alias.path)
  t.same(await links(arb, alias), [null])
  t.equal(fs.readlinkSync(resolve(dir, 'lib/node_modules/.bin/tool')), '../alias/cli')
  const seen = (name, to) => {
    const pkg = item(name, { isLink: true, target: source, package: { name, bin: 'cli' } })
    fs.symlinkSync(to, pkg.path)
    return links(arb, pkg)
  }
  t.same(await seen('gone', 'missing'), [false])
  await t.rejects(seen('wrong', 'b'), { code: 'EUNSAFEBIN' })
  await t.rejects(seen('loop', 'loop'), { code: 'ELOOP' })
  await t.rejects(links(arb, item('a', { globalTop: true })), { code: 'EUNSAFEBIN' })
  t.equal(fs.readFileSync(resolve(dir, 'bin/tool/keep'), 'utf8'), 'kept')
})

t.test('staging failure keeps existing file, missing parent cannot publish', async t => {
  const dir = t.testdir({ ...example(), bin: { tool: 'prior' } })
  const { arb, item } = setup(dir, true)
  const cause = new Error('rename failed')
  const fixture = item('a', { globalTop: true })
  const fail = inject('arb-bin-links.cjs', { 'node:fs': { renameSync: () => { throw cause } } })
  t.equal(await fail.links(arb, fixture).catch(error => error), cause)
  const gone = inject('arb-bin-links.cjs', { 'arb-bin-file.cjs': { parent: () => false } })
  await t.rejects(gone.links(arb, fixture), { code: 'EUNSAFEBIN' })
  t.same(fs.readdirSync(resolve(dir, 'bin')), ['tool'])
  t.equal(fs.readFileSync(resolve(dir, 'bin/tool'), 'utf8'), 'prior')
})
