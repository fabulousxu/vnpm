'use strict'

const t = require('tap')
const { join } = require('node:path')
const { Node } = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const create = require('../vnpm-adapter/workspaces/arb-ideal-candidate.cjs')
const { resolve } = require('../vnpm-adapter/workspaces/arb-spec.cjs')

const sample = (path, opts = {}, read = async () => ({ name: 'x' })) => {
  const tree = { realpath: path, meta: { checkYarnLock: s => s } }
  const arb = { idealTree: tree, options: opts, installLinks: opts.installLinks }
  const state = { manifest: read, manifests: new Map(), linkNodes: new Set(), loadFailures: new Set() }
  const parent = new Node({ path, pkg: { name: 'p' } })
  const candidate = (raw, edge = { from: parent, rawSpec: raw }) =>
    create(arb, state, 'x', resolve('x', raw, path), parent, edge)
  return { state, tree, parent, candidate }
}

t.test('internal and transitive directory references', async t => {
  const path = t.testdir({ x: { 'package.json': '{"name":"x"}' } })
  const { state, tree, candidate, parent } = sample(path, { installLinks: true })
  const first = await candidate('file:./x')
  t.equal(first.isLink, true)
  t.equal(state.linkNodes.has(first), true)
  t.equal(first.realpath, join(path, 'x'))
  const missing = await candidate('file:./missing')
  t.equal(missing.isLink, true)
  t.equal(state.linkNodes.has(missing), true)
  tree.workspaces = new Map([['x', join(path, 'x')]])
  let existing = { isWorkspace: true, satisfies: () => true }
  tree.edgesOut = new Map([['x', { get to () { return existing } }]])
  t.equal(await candidate('^1'), existing)
  existing = null
  parent.resolved = 'file:' + join(path, 'source')
  const dep = await candidate('file:../x')
  t.equal(dep.isLink, false)
  t.equal(dep.errors.length, 0)
  t.equal(state.manifests.has('x@file:' + join(path, 'x')), true)
})

t.test('record the exact failure and keep internal errors distinct', async t => {
  const path = process.cwd()
  const { state, candidate } = sample(path, { allowDirectory: 'none' })
  const blocked = await candidate('file:./local')
  t.equal(state.loadFailures.has(blocked), true)
  t.match(blocked.errors, [{ requiredBy: '.', code: 'EALLOWDIRECTORY' }])
  const bad = await candidate('^1', { rawSpec: '^1', from: { location: 'owner' } })
  t.match(bad.errors, [{ requiredBy: 'owner', code: 'EINCOMPLETEMANIFEST' }])
  t.equal(state.loadFailures.has(bad), true)
  const error = new Error('local')
  const fail = sample(path, {}, async () => { throw error })
  t.equal((await fail.candidate('2')).errors[0], error)
  const channel = Object.assign(new Error('transport'), { code: 'EAPIPROTOCOL' })
  const internal = sample(path, {}, async () => { throw channel })
  await t.rejects(internal.candidate('1'), channel)
  t.equal(internal.state.loadFailures.size, 0)
})

t.test('apply extensions in order before node creation', async t => {
  const { state, parent, candidate } = sample(process.cwd(), {}, async () => ({ name: 'x', version: '2.0.0' }))
  const marker = {}
  state.npmExtension = { apply: pkg => ({ pkg: { ...pkg, description: 'changed' }, applied: marker }) }
  state.packageExtensions = { present: true, apply (pkg) {
    t.equal(pkg.description, 'changed')
    return { pkg: { ...pkg, dependencies: { q: '^1' } }, applied: ['x@2'] }
  } }
  const n = await candidate('^2')
  t.equal(n.npmExtensionApplied, marker)
  t.strictSame(n.packageExtensionsApplied, ['x@2'])
  t.equal(n.edgesOut.get('q').rawSpec, '^1')
  t.equal(n.parent, parent)
})

t.test('external directories follow the installLinks option', async t => {
  const base = t.testdir({ project: {}, other: { 'package.json': '{"name":"x"}' } })
  const path = join(base, 'project')
  for (const installLinks of [false, true]) {
    const { state, candidate } = sample(path, { installLinks })
    const n = await candidate('file:../other')
    t.equal(n.isLink, !installLinks)
    t.equal(state.linkNodes.has(n), !installLinks)
    t.equal(state.manifests.size, installLinks ? 1 : 0)
  }
})
