'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const tar = require('tar')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const run = require('../vnpm-adapter/workspaces/arb-reify-node.cjs')
const inject = require('./fixtures/vnpm-inject.cjs')
const reify = Symbol.for('reifyNode')
const check = Symbol.for('checkBins')
const trash = Symbol.for('trashList')

const fixture = t => {
  const name = 'demo'
  const version = '1.0.0'
  const pkg = { name, version, _id: name + '@' + version }
  const data = { ...pkg, scripts: { install: 'do-not-run', bad: false } }
  const path = t.testdir({ package: { 'package.json': JSON.stringify(data), marker: 'payload' } })
  const file = resolve(path, 'local.tgz')
  tar.c({ file, cwd: path, sync: true, gzip: true }, ['package'])
  const location = 'node_modules/demo'
  const dest = resolve(path, location)
  const node = {
    name, location, version, resolved: 'file:' + file, package: pkg, path: dest,
    parent: { path }, binPaths: [resolve(path, 'node_modules/.bin/demo')],
    edgesIn: new Set(), edgesOut: new Map(),
  }
  const arb = new Arborist({
    path, cache: resolve(path, 'cache'), registry: 'https://registry.test/', offline: true,
    ignoreScripts: true, preferOnline: true, allowRemote: 'none',
  })
  arb.addTracker('reify')
  return { arb, node, path, dest, state: { validated: new Set() } }
}

t.test('deliver a local store node, then a link and a damaged lock entry', async t => {
  const { arb, node, path, dest } = fixture(t)
  node.isInStore = true
  node.package.deprecated = 'old release'
  const events = []
  const log = (...event) => events.push(event)
  process.on('log', log)
  try {
    t.equal(await arb[reify](node), node)
  } finally {
    process.off('log', log)
  }
  t.same(events, [['warn', 'deprecated', 'demo@1.0.0: old release']])
  t.same(node.package.scripts, { install: 'do-not-run' })
  t.equal(fs.readFileSync(resolve(dest, 'marker'), 'utf8'), 'payload')
  delete node.package.deprecated
  node.realpath = resolve(path, 'package')
  node.isLink = true
  t.equal(await arb[reify](node), node)
  t.equal(fs.realpathSync(dest), node.realpath)
  node.isLink = false
  node.version = ''
  node.resolved = null
  t.equal(await arb[reify](node), node)
  t.equal(node.parent, null)
  t.equal(node.fsParent, null)
  t.same([...arb[trash]], [dest, ...node.binPaths])
  arb.finishTracker('reify')
})

t.test('distinguish version requests, direct workspace edges and registry origins', async t => {
  const { arb, state, node, dest } = fixture(t)
  const tasks = []
  const fn = async (a, spec, dir, opts) => {
    t.equal(a, arb)
    t.equal(dir, dest)
    tasks.push([spec, opts._isRoot, opts.allowRemote, opts.replaceRegistryHost])
  }
  const dep = { name: node.name, valid: true, spec: '*', rawSpec: '*', from: {} }
  // The constructor installs a default even when no option was supplied.
  // Check that case separately from an explicitly absent runtime policy.
  t.equal(arb.options.replaceRegistryHost, 'registry.npmjs.org')
  node.edgesIn.add(dep)
  const defaults = []
  const record = async (a, spec, dir, opts) => {
    t.equal(a, arb)
    t.equal(dir, dest)
    defaults.push([spec, opts._isRoot, opts.allowRemote, opts.replaceRegistryHost])
  }
  node.resolved = null
  await run(arb, state, node, record)
  dep.from.isWorkspace = true
  node.resolved = 'https://registry.test/demo/-/demo-1.0.0.tgz'
  await run(arb, state, node, record)
  dep.from.isWorkspace = false
  dep.valid = false
  node.isRootDependency = true
  await run(arb, state, node, record)
  t.same(defaults, [
    ['demo@1.0.0', false, 'none', 'registry.npmjs.org'],
    ['demo@' + node.resolved, true, 'all', 'never'],
    ['demo@' + node.resolved, true, 'none', 'registry.npmjs.org'],
  ])
  arb.options.replaceRegistryHost = undefined
  dep.valid = true
  node.isRootDependency = false
  node.resolved = null
  await run(arb, state, node, fn)
  dep.from.isWorkspace = true
  node.resolved = 'https://registry.test/demo/-/demo-1.0.0.tgz'
  await run(arb, state, node, fn)
  dep.from.isWorkspace = false
  dep.valid = false
  node.isRootDependency = true
  await run(arb, state, node, fn)
  t.same(tasks, [
    ['demo@1.0.0', false, 'none', undefined],
    ['demo@' + node.resolved, true, 'all', 'never'],
    ['demo@' + node.resolved, true, 'none', undefined],
  ])
})

t.test('optional handling distinguishes ordinary and patch failures', async t => {
  const { arb, node } = fixture(t)
  const fail = Object.assign(new Error('stop'), { code: 'EOTHER' })
  arb[check] = async () => { throw fail }
  t.equal(await arb[reify](node).catch(e => e), fail)
  node.optional = true
  fail.code = 'EPATCHFAILED'
  t.equal(await arb[reify](node).catch(e => e), fail)
  fail.code = 'EOTHER'
  t.equal(await arb[reify](node), node)
  t.ok(node.inert)
  t.same([...arb[trash]], [node.path, ...node.binPaths])
})

t.test('debug path, before calling the controlled delivery function', async t => {
  const { arb, node, state, dest } = fixture(t)
  const debug = fn => fn()
  const messages = []
  debug.log = (...args) => messages.push(args)
  const subject = inject('arb-reify-node.cjs', { 'arborist/lib/debug.js': debug })
  const nothing = async () => {}
  t.equal(await subject(arb, state, node, nothing), node)
  fs.mkdirSync(dest, { recursive: true })
  t.equal(await subject(arb, state, node, nothing), node)
  fs.rmdirSync(dest)
  fs.writeFileSync(dest, 'old')
  await t.rejects(subject(arb, state, node, nothing), { code: 'ENOTDIR', path: dest })
  t.same(messages, [['unpacking into a non-directory', node]])
  const stale = Object.assign(new Error('changed'), { code: 'ESTALE' })
  const bad = inject('arb-reify-node.cjs', {
    'arborist/lib/debug.js': debug, 'node:fs/promises': { lstat: async () => { throw stale } },
  })
  t.equal(await bad(arb, state, node, nothing).catch(e => e), stale)
})
