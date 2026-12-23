'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const { validate, destination, link } = require('../vnpm-adapter/workspaces/arb-reify-link.cjs')
const trash = Symbol.for('trashList')
const state = () => ({ createdLinks: new Set(), validated: new Set(), retiredPaths: {} })

t.test('ordinary links, root overrides and stored paths', t => {
  const node = {
    name: 'dep', path: '/app/node_modules/dep', realpath: '/app/actual',
    edgesIn: [{ from: { isRoot: false } }], resolved: 'file:../stored/./a',
  }
  t.equal(destination(node), '../actual')
  node.root = {}
  t.equal(destination(node), '../actual')
  node.root.target = { package: {}, path: '/app' }
  t.equal(destination(node), '../actual')
  node.root.target.package.overrides = { dep: 'other' }
  t.equal(destination(node), '../stored/a')
  node.root.target.package.overrides.dep = 'file:../outside'
  t.equal(destination(node), '../../outside')
  node.root.target.package.overrides = {}
  node.edgesIn.push({ from: { isRoot: true }, overrides: {} })
  t.equal(destination(node), '../stored/a')
  node.root = null
  t.equal(destination(node), '../stored/a')
  node.resolved = 'https://example.test/file.tgz'
  t.equal(destination(node), '../actual')
  t.end()
})

t.test('check node_modules once and unlink only a non-directory entry', async t => {
  const path = t.testdir({ original: { keep: 'saved' } })
  const nm = resolve(path, 'node_modules')
  const arb = new Arborist({ path, offline: true })
  const s = state()
  fs.symlinkSync('original', nm)
  arb.options.force = true
  await validate(arb, s, nm)
  t.ok(fs.lstatSync(nm).isSymbolicLink())
  arb.options.force = false
  await validate(arb, s, nm)
  t.notOk(fs.existsSync(nm))
  t.notOk(s.validated.has(nm))
  t.equal(fs.readFileSync(resolve(path, 'original/keep'), 'utf8'), 'saved')
  await validate(arb, s, nm)
  t.ok(s.validated.has(nm))
  fs.mkdirSync(nm)
  await validate(arb, s, nm)
  const nested = state()
  await validate(arb, nested, nm)
  t.ok(nested.validated.has(nm))
  const missing = resolve(nm, 'absent/node_modules')
  await validate(arb, s, missing)
  t.ok(s.validated.has(missing))
  fs.symlinkSync('../original', resolve(nm, 'symlink'))
  await t.rejects(validate(arb, s, resolve(nm, 'symlink/node_modules')), { code: 'EUNSAFEPATH' })
})

t.test('strict links move an original aside only once and track actual creations', async t => {
  const path = t.testdir({ node_modules: { '@s': { pkg: 'original' } }, real: {} })
  const arb = new Arborist({ path, offline: true, strictAllowScripts: true })
  const s = state()
  const node = { path: resolve(path, 'node_modules/@s/pkg'), realpath: resolve(path, 'real') }
  node.isUndeclaredWorkspaceLink = true
  await link(arb, s, node)
  t.equal(fs.readFileSync(node.path, 'utf8'), 'original')
  t.equal(s.createdLinks.size, 0)
  node.isUndeclaredWorkspaceLink = false
  await link(arb, s, node)
  await link(arb, s, node)
  t.equal(fs.readlinkSync(node.path), '../../real')
  t.same([...s.createdLinks], [node.path])
  t.same([...arb[trash]], [s.retiredPaths[node.path]])
  t.equal(fs.readFileSync(s.retiredPaths[node.path], 'utf8'), 'original')
  node.path = resolve(path, 'node_modules/plain')
  await link(arb, s, node)
  t.equal(fs.readlinkSync(node.path), '../real')
  t.equal(arb[trash].size, 1)
  node.path = resolve(path, 'other')
  await t.rejects(link(arb, s, node), { code: 'EUNSAFEPATH' })
  t.notOk(fs.existsSync(node.path))
})

t.test('strict link inspection errors precede renaming and keep the logical path', async t => {
  const inject = require('./fixtures/vnpm-inject.cjs')
  const path = t.testdir({ node_modules: { dep: 'preserved' }, source: {} })
  const node = { path: resolve(path, 'node_modules/dep'), realpath: resolve(path, 'source') }
  const arb = new Arborist({ path, offline: true, strictAllowScripts: true })
  const s = state()
  const failure = Object.assign(new Error('denied'), { code: 'EACCES' })
  let inspected
  const failing = inject('arb-reify-link.cjs', {
    'node:fs/promises': { lstat: async key => {
      inspected = key
      failure.path = key
      failure.message = 'denied ' + key
      throw failure
    } },
  })
  t.equal(await failing.link(arb, s, node).catch(error => error), failure)
  t.match(inspected, /^\/proc\/self\/fd\/\d+\/dep$/)
  t.equal(failure.path, node.path)
  t.equal(failure.message, 'denied ' + node.path)
  t.equal(fs.readFileSync(node.path, 'utf8'), 'preserved')
  t.strictSame(s.retiredPaths, {})
  t.equal(s.createdLinks.size, 0)
  t.equal(arb[trash].size, 0)
})
