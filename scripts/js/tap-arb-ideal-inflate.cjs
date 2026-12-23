'use strict'

const t = require('tap')
const { join } = require('node:path')
const { Node, Shrinkwrap } = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const inflate = require('../vnpm-adapter/workspaces/arb-ideal-inflate.cjs')

t.test('upgrade metadata without disturbing failed nodes or hidden lock versions', async t => {
  const path = process.cwd()
  const root = new Node({ path, pkg: { name: 'p', dependencies: { n: '^1' } } })
  const meta = new Shrinkwrap({ path })
  meta.reset()
  meta.loadedFromDisk = true
  meta.originalLockfileVersion = 1
  root.meta = meta
  const n = new Node({ parent: root, name: 'n', pkg: { name: 'n', version: '1.0.0' } })
  const x = new Node({ parent: root, name: 'x', pkg: { name: 'x', version: '1.0.0' } })
  new Node({ path: join(path, 'outside'), root, pkg: { name: 'detached' } })
  const untouched = x.package
  const trackers = new Set()
  const arb = {
    options: {}, idealTree: root,
    addTracker (key) { trackers.add(key) },
    finishTracker (key) { t.ok(trackers.delete(key)) },
  }
  const err = new Error('metadata')
  const calls = []
  const state = { manifest: async (spec, opts) => {
    calls.push([spec.name, opts.fullMetadata])
    if (spec.name === 'x') {
      throw err
    }
    return { name: 'n', version: '1.1.0', _id: 'discarded', dependencies: { x: '*' } }
  } }
  const warnings = []
  const listener = (...args) => {
    if (args[0] === 'warn') {
      warnings.push(args)
    }
  }
  process.on('log', listener)
  try {
    await inflate(arb, state)
    t.strictSame(calls, [['n', false], ['x', false]])
    t.equal(n.package._id, 'n@1.1.0')
    t.equal(x.package, untouched)
    t.equal(x.extraneous, false)
    t.equal(trackers.size, 0)
    t.equal(warnings.length, 2)
    t.equal(warnings[1][3], err)
    t.equal(meta.originalLockfileVersion, Shrinkwrap.defaultLockfileVersion)
    await inflate(arb, state)
    t.equal(calls.length, 2)
    meta.originalLockfileVersion = 1
    arb.options.lockfileVersion = 2
    await inflate(arb, state)
    t.equal(meta.originalLockfileVersion, 1)
    t.equal(warnings.length, 3)
    const broken = Object.assign(new Error('transport'), { code: 'EAPIPROTOCOL' })
    await t.rejects(inflate(arb, { manifest: async () => { throw broken } }), broken)
  } finally {
    process.off('log', listener)
  }
})

t.test('a file source wins over a recorded version, hidden metadata keeps its version', async t => {
  const root = new Node({ path: process.cwd(), pkg: { name: 'p' } })
  const meta = new Shrinkwrap({ path: root.path, hiddenLockfile: true })
  meta.reset()
  meta.loadedFromDisk = true
  meta.originalLockfileVersion = 1
  root.meta = meta
  const n = new Node({ parent: root, name: 'n', pkg: { name: 'n', version: '1.0.0' } })
  n.resolved = 'file:../local.tgz'
  let seen
  await inflate({ options: {}, idealTree: root, addTracker () {}, finishTracker () {} }, {
    async manifest (spec) {
      seen = spec
      return { name: 'n', version: '1.0.1' }
    },
  })
  t.equal(seen.type, 'file')
  t.equal(seen.rawSpec, 'file:../local.tgz')
  t.equal(meta.originalLockfileVersion, 1)
})
