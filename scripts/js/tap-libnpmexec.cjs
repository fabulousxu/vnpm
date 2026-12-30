'use strict'

const t = require('tap')
const { join } = require('node:path')
const { readFileSync } = require('node:fs')
const exec = require('../vnpm-adapter/workspaces/libnpmexec')

t.test('public exec runs a controlled local command and preserves its status', async t => {
  const path = t.testdir({ 'package.json': '{"name":"test","version":"1.0.0"}' })
  const options = { path, runPath: path, offline: true }
  const result = await exec({ ...options, call: 'echo test > ran' })
  t.equal(result.code, 0)
  t.equal(result.event, 'npx')
  t.equal(readFileSync(join(path, 'ran'), 'utf8'), 'test\n')
  await t.rejects(exec({ ...options, call: 'exit 41' }), { code: 41 })
})

const inject = require('./fixtures/vnpm-inject.cjs')
const { load } = require('../vnpm-adapter/workspaces/exec-actual.cjs')
const create = require('../vnpm-adapter/workspaces/exec-discover.cjs')
const { request, missing } = require('../vnpm-adapter/workspaces/exec-match.cjs')
const { input } = require('../vnpm-adapter/workspaces/exec-log.cjs')
const { localFileExists } = require('../vnpm-adapter/workspaces/libnpmexec/lib/file-exists.js')
const getBin = require('../vnpm-adapter/workspaces/libnpmexec/lib/get-bin-from-manifest.js')
const review = require('../vnpm-adapter/workspaces/libnpmexec/lib/strict-allow-scripts-preflight.js')

t.test('tree overrides, linked inventory and lookup errors', async t => {
  const path = t.testdir({ 'package.json': '{"name":"p","version":"1.0.0"}' })
  const actualTree = {}
  t.equal(await load(path, { actualTree }), actualTree)
  await t.rejects(load(path, { root: {} }), { code: 'ENOTSUP' })
  const tree = await load(path, { installStrategy: 'linked' })
  t.throws(() => tree.inventory.query('name', 'p'), { code: 'ENOTSUP' })
  const payload = { name: 'Error', code: 'ETEST', message: 'failure', details: {} }
  const fake = inject('exec-actual.cjs', {
    'bridge.cjs': { call: async () => [[], ['vnpm/1', false, payload]] },
  })
  await t.rejects(fake.load(path, {}), { code: 'ETEST', message: 'failure' })
  const anon = { package: {}, pkgid: 'anon', realpath: path, depth: 0 }
  const absent = { inventory: { query: () => new Set([anon]) } }
  const manifest = { name: 'p', version: '1.0.0' }
  t.equal((await missing(absent, request('p@1.0.0'), async () => manifest)).manifest, manifest)
})

t.test('inventory selection stops at the first matching candidate', async t => {
  const never = async () => t.fail('a matching node needs no manifest')
  const top = {
    get depth () { return 0 },
    pkgid: 'p@1.0.0',
    package: { version: '1.0.0', resolved: '/src/p' },
    get realpath () { throw new Error('resolved already matched') },
  }
  const nested = { depth: 1, get pkgid () { throw new Error('non-top node') } }
  let closed = 0
  const inventory = { * query () {
    try {
      yield nested
      yield top
      throw new Error('exhausted')
    } finally {
      closed++
    }
  } }
  const tree = { inventory }
  t.equal((await missing(tree, request('p@1.0.0'), never, false, true)).node, top)
  t.equal((await missing(tree, request('p@^1'), never, false, true)).node, top)
  t.equal(closed, 2)
  const manifest = { name: 'p', _resolved: '/src/p' }
  const local = { inventory: { query: () => [top] } }
  t.equal((await missing(local, request('p@latest'), async () => manifest)).node, top)
  const linked = { inventory: { query: () => [{ package: {}, realpath: '/src/p' }] } }
  t.equal((await missing(linked, request('p@latest'), async () => manifest)).node.realpath, '/src/p')
  const directory = { inventory: { query: () => t.fail('a local directory is always fetched') } }
  t.equal((await missing(directory, request('./p'), async () => manifest)).manifest, manifest)
})

t.test('protocol failures during local and global discovery propagate', async t => {
  const path = t.testdir()
  const err = Object.assign(new Error('transport'), { code: 'EAPIPROCESS' })
  const stop = async () => { throw err }
  const local = create({ manifest: stop })
  const first = local({ args: ['p'], path })
  await t.rejects(first, { code: err.code })
  t.equal(await first.catch(e => e), err)
  class Arborist {
    constructor (opts) {
      this.opts = opts
    }

    async loadActual () {
      if (this.opts.global) {
        throw err
      }
      return { inventory: { query: () => new Set() } }
    }
  }
  const manifest = async spec => typeof spec === 'string' ? {} :
    { name: 'z', version: '1.0.0', bin: { z: './z' } }
  const command = create({ manifest, Arborist })
  const opts = { args: ['z@1.0.0'], path, globalPath: join(path, 'global'),
    globalBin: join(path, 'bin'), localBin: join(path, 'node_modules/.bin') }
  const second = command(opts)
  await t.rejects(second, { code: err.code })
  t.equal(await second.catch(e => e), err)
})

t.test('input hook and default reader both return their results', async t => {
  t.equal(await input.read(() => 'fallback'), 'fallback')
  const listen = (kind, resolve) => {
    t.equal(kind, 'read')
    resolve('intercept')
  }
  process.on('input', listen)
  try {
    t.equal(await input.read(() => t.fail('unexpected fallback')), 'intercept')
  } finally {
    process.off('input', listen)
  }
  const { NODE, CI } = process.env
  try {
    delete process.env.NODE
    process.env.CI = 'false'
    t.equal(inject('exec-ci.cjs', {}).isCI, false)
    delete process.env.CI
    process.env.NODE = '/app/.heroku/node/bin/node'
    t.equal(inject('exec-ci.cjs', {}).isCI, true)
  } finally {
    for (const [key, value] of Object.entries({ NODE, CI })) {
      if (value === undefined) {
        delete process.env[key]
      } else {
        process.env[key] = value
      }
    }
  }
})

t.test('invalid inputs and incomplete script evidence', async t => {
  const path = t.testdir()
  await t.rejects(localFileExists(path, 5, path), { code: 'ERR_INVALID_ARG_TYPE' })
  await t.rejects(localFileExists(path, 'missing', 1), { code: 'ERR_INVALID_ARG_TYPE' })
  t.equal(getBin({ bin: { foo: 'x', bar: 'x' } }), 'foo')
  for (const name of [null, undefined, 3]) {
    t.throws(() => getBin({ name }), TypeError)
  }
  const opts = { strictAllowScripts: true }
  await t.rejects(review({ idealTree: {} }, opts), { code: 'EINVALIDTREE' })
  const inventory = new Set([{ name: 'p', path, isProjectRoot: true }])
  t.equal(await review({ idealTree: { inventory } }, opts), undefined)
})

t.test('overlapping public jobs release only their last synchronous worker', async t => {
  const { callSync, invoke } = require('../vnpm-adapter/workspaces/exec-pure.cjs')
  const listeners = () => ['beforeExit', 'exit'].map(key => process.listenerCount(key))
  const base = listeners()
  const query = () => callSync('exec.initial', ['', [], []])
  const active = base.map(count => count + 1)
  t.strictSame(query(), [true, false])
  t.strictSame(listeners(), base)
  let release
  const first = invoke(async () => {
    t.strictSame(query(), [true, false])
    await new Promise(resolve => { release = resolve })
    t.strictSame(query(), [true, false])
  })
  try {
    t.strictSame(listeners(), active)
    t.strictSame(query(), [true, false])
    await t.rejects(invoke(async () => {
      t.strictSame(query(), [true, false])
      throw new TypeError('failed')
    }), { message: 'failed' })
    t.strictSame(listeners(), active)
  } finally {
    release()
    await first
  }
  t.strictSame(listeners(), base)
})
