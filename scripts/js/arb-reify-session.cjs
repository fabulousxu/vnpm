'use strict'

// test/arborist/reify.js: run the whole install with local archives.
// Count the real JSON workers. Extraction bytes still use the binary channel.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { write, graph } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const tar = old('tar')
const original = old('@npmcli/arborist')
const children = require('node:child_process')
const execFile = children.execFile
let singles = 0
children.execFile = (file, flags, ...args) => {
  if (file === binary && flags.length === 0) {
    singles++
  }
  return execFile(file, flags, ...args)
}
const { binary, scoped, call } = require('../../workspaces/bridge.cjs')
children.execFile = execFile
const calls = require('../../workspaces/calls.cjs')
const open = calls.open
const sessions = []
calls.open = (...args) => {
  const worker = open(...args)
  const row = { methods: [], done: false }
  sessions.push(row)
  return {
    call (method, input) {
      assert(!row.done)
      row.methods.push(method)
      return worker.call(method, input)
    },
    async close () {
      assert(!row.done)
      await worker.close()
      row.done = true
    },
  }
}
const current = require('../../workspaces/arborist')
calls.open = open
// Cache hits contain elapsed Date.now() time. Supply both installs with
// the same clock and compare every emitted message without rewriting it.
const now = Date.now()
Date.now = () => now
const deps = {}
for (let i = 0; i < 8; i++) {
  const name = 'demo-' + i
  const file = resolve(name + '.tgz')
  const cwd = write(resolve('src-' + i), {
    package: { 'package.json': JSON.stringify({ name, version: '1.0.' + i }), data: name },
  })
  tar.c({ cwd, file, gzip: true, portable: true, sync: true }, ['package'])
  deps[name] = 'file:' + file
}

const install = async (Api, effects, index, count, mode, serial) => {
  const path = resolve('install-' + index)
  const dependencies = Object.fromEntries(Object.entries(deps).slice(0, count))
  write(path, { 'package.json': JSON.stringify({ name: 'root', version: '1.0.0', dependencies }) })
  const cache = resolve('cache-' + index)
  const arb = new Api({ path, cache, offline: true, ignoreScripts: true, audit: false, ...mode })
  const before = snapshot(path)
  if (serial) {
    // Ensure both readers observe the same ordering in this trial.
    const key = Symbol.for('reifyNode')
    const unpack = arb[key].bind(arb)
    let tail = Promise.resolve()
    arb[key] = node => (tail = tail.then(() => unpack(node)))
  }
  try {
    await arb.buildIdealTree()
    assert.deepEqual(snapshot(path), before)
    if (Api === current) {
      assert(sessions.every(row => row.done))
      sessions.length = 0
      singles = 0
    }
    const result = await arb.reify()
    assert.equal(result, arb.actualTree)
    assert.equal(result.inventory.size, count + 1)
    if (mode.dryRun) {
      assert.deepEqual(snapshot(path), before)
    } else if (!mode.packageLockOnly) {
      for (const name of Object.keys(dependencies)) {
        assert.equal(fs.readFileSync(resolve(path, 'node_modules', name, 'data'), 'utf8'), name)
      }
    }
    return graph(result, Api)
  } finally {
    assert.equal(scoped.getStore(), undefined)
    effects.push(snapshot(path))
    if (Api === original) {
      fs.renameSync(path, path + '-original')
      if (fs.existsSync(cache)) {
        fs.renameSync(cache, cache + '-original')
      }
    }
  }
}

const verify = (count, serial) => {
  fs.appendFileSync('arb-reify-workers.jsonl', JSON.stringify({ count, serial, singles, sessions }) + '\n')
  assert.equal(singles, 0)
  assert.equal(sessions.length, Number(count > 0))
  if (count) {
    const [{ methods, done }] = sessions
    assert(done)
    const expected = Array.from({ length: count }, () => ['pack.begin', 'pack.lookup']).flat()
    if (serial) {
      assert.deepEqual(methods, expected)
    }
    // No prefix of a concurrent trace may contain more lookups than starts.
    let waiting = 0
    for (const method of methods) {
      assert(['pack.begin', 'pack.lookup'].includes(method))
      waiting += method === 'pack.begin' ? 1 : -1
      assert(waiting >= 0)
    }
    assert.equal(waiting, 0)
    assert.equal(methods.length, 2 * count)
  }
}

const overlapping = async (Api, index, count, fail) => {
  const delayed = Promise.withResolvers()
  const late = []
  const errors = []
  const jobs = []
  const paths = []
  const load = Symbol.for('loadTrees')
  const entered = Promise.withResolvers()
  let active = 0
  singles = 0
  sessions.length = 0
  for (let i = 0; i < count; i++) {
    const path = resolve('parallel-' + index + '-' + i, 'root')
    write(path, { 'package.json': '{"name":"root","version":"1.0.0"}' })
    const arb = new Api({ path, offline: true, ignoreScripts: true, audit: false })
    const originalLoad = arb[load].bind(arb)
    const reason = new Error('stop ' + i)
    const input = ['relative', path, resolve(path, 'pkg-' + i)]
    paths.push('pkg-' + i)
    errors.push(reason)
    arb[load] = async options => {
      assert.equal(typeof scoped.getStore(), 'function')
      assert.equal(await call('arb.paths', input), paths[i])
      if (++active === count) {
        entered.resolve()
      }
      await entered.promise
      assert.equal(sessions.length, count)
      late[i] = delayed.promise.then(() => call('arb.paths', input))
      assert.equal(await call('arb.paths', input), paths[i])
      if (fail && i % 2 === 0) {
        throw reason
      }
      return originalLoad(options)
    }
    jobs.push(arb.reify())
  }
  const results = await Promise.allSettled(jobs)
  assert.equal(scoped.getStore(), undefined)
  for (const [i, result] of results.entries()) {
    if (fail && i % 2 === 0) {
      assert.equal(result.status, 'rejected')
      assert.equal(result.reason, errors[i])
    } else {
      assert.equal(result.status, 'fulfilled')
      assert.equal(result.value.name, 'root')
      assert.equal(result.value.package.name, 'root')
      assert.equal(result.value.path, resolve('parallel-' + index + '-' + i, 'root'))
    }
  }
  assert.equal(singles, 0)
  assert.deepEqual(sessions, Array.from({ length: count }, () =>
    ({ methods: ['arb.paths', 'arb.paths'], done: true })))
  delayed.resolve()
  assert.deepEqual(await Promise.all(late), paths)
  assert.equal(singles, count)
  assert.equal(sessions.length, count)
  return [sessions, singles]
}

const tests = async (compare, protect, contrast) => {
  let index = 0
  for (const count of [0, 1, 3, 8]) {
    for (const mode of [{}, { packageLockOnly: true }, { dryRun: true }, { save: false }]) {
      index++
      const { state } = await compare((Api, effects) => install(Api, effects, index, count, mode, count > 1))
      assert(!state.error)
      verify(mode.packageLockOnly || mode.dryRun ? 0 : count, true)
    }
  }
  for (const count of [3, 8]) {
    for (const mode of [{}, { save: false }]) {
      index++
      // Keep both original traces, including the concurrent cache-hit order.
      // Every hit must be in the final block, with the exact package and URI.
      const { js, candidate } = await contrast((Api, effects) => install(Api, effects, index, count, mode, false))
      assert(!js.state.error)
      assert.deepEqual(candidate.state, js.state)
      assert.deepEqual(candidate.effects, js.effects)
      assert.deepEqual(candidate.logs.slice(0, -count), js.logs.slice(0, -count))
      const expected = Object.entries(deps).slice(0, count).map(([name, spec]) =>
        ['http', 'cache', name + '@' + spec + ' 0ms (cache hit)'])
      for (const trace of [js, candidate]) {
        assert.equal(trace.logs.filter(line => line[1] === 'cache').length, count)
        assert.deepEqual(trace.logs.slice(-count).sort(), expected)
      }
      verify(count, false)
    }
  }
  for (const count of [1, 2, 4, 7]) {
    for (const fail of [false, true]) {
      const { state } = await protect(Api => overlapping(Api, ++index, count, fail))
      assert(!state.error)
    }
  }
}

run('arb-reify-session', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
