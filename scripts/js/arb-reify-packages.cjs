'use strict'

const assert = require('node:assert/strict')
const EventEmitter = require('node:events')
const fs = require('node:fs')
const { write } = require('./arb-tree.cjs')
const { snapshot } = require('./arb-package-files.cjs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const handling = require('../../workspaces/arborist/lib/signal-handling.js')
const upstream = old('@npmcli/arborist/lib/signal-handling.js')
const install = require('../../workspaces/arb-reify-packages.cjs')
const payloads = Symbol.for('bundledPayloadPaths')
const names = ['retireShallowNodes', 'createSparseTree', 'loadBundlesAndUpdateTrees', 'submitQuickAudit',
  'unpackNewModules', 'moveBackRetiredUnchanged', 'build', 'removeTrash']
const rollback = ['rollbackRetireShallowNodes', 'rollbackCreateSparseTree', 'rollbackMoveBackRetiredUnchanged']
const submit = obj => {
  for (let cls = obj; cls; cls = Object.getPrototypeOf(cls)) {
    const sym = Object.getOwnPropertySymbols(cls).find(key => key.description === names[3])
    if (sym) {
      return sym
    }
  }
  assert.fail('missing private report step')
}

// Only the EventEmitter below receives events. Never signal this process.
const trial = (opts, position, mask) => async (Api, effects) => {
  const path = resolve('project')
  const arb = new Api({ path, offline: true, ignoreScripts: true, workspacesEnabled: false, ...opts })
  const source = new EventEmitter()
  const handler = Api === original ? upstream : handling
  const previous = handler.process
  handler.process = source
  const report = Api === original ? submit(arb) : Symbol('report')
  const state = { createdLinks: new Set(['old']) }
  arb[payloads].add('old')
  const end = new Error('end of installation')
  const failed = new Error('controlled step error')
  const undo = new Error('controlled rollback error')
  const received = []
  const visits = []
  const signal = mask & 8 ? 'SIGINT' : 'SIGTERM'
  if (mask & 16) {
    source.on(signal, () => effects.push(['listener', signal]))
  }
  const log = (action, error) => {
    effects.push([action, source.listenerCount(signal), source.listenerCount('beforeExit'),
      arb[payloads].size, error === failed, error?.signal, error?.message])
  }
  try {
    arb[Symbol.for('loadTrees')] = async () => {}
    arb[Symbol.for('diffTrees')] = async () => {}
    arb[Symbol.for('saveIdealTree')] = async () => { throw end }
    names.forEach((name, i) => {
      arb[i === 3 ? report : Symbol.for(name)] = async function (...args) {
        assert.equal(this, arb)
        assert.equal(args.length, 0)
        assert.equal(arb[payloads].size, 0)
        visits.push(name)
        log(name)
        if (i === position) {
          if (mask & 1) {
            source.emit(signal)
          }
          if (mask & 2) {
            throw failed
          }
        }
      }
    })
    for (const name of rollback) {
      arb[Symbol.for(name)] = async function (error) {
        assert.equal(this, arb)
        received.push(name)
        log(name, error)
        if (mask & 4) {
          throw undo
        }
      }
    }
    const task = Api === original ? arb.reify() : install(arb, state, () => arb[report]())
    const result = await task.then(() => undefined, error => error === end ? undefined : error)
    if (result instanceof assert.AssertionError) {
      throw result
    }
    log('completed', result)
    if (Api === current) {
      assert.equal(state.createdLinks.size, 0)
    }
    const write = !opts.dryRun && !opts.packageLockOnly
    const stopped = !!(mask & 1) && write
    const rejected = !!(mask & 2) && !opts.dryRun && (write || position === 3)
    const attempted = stopped || rejected
    assert.deepEqual(visits, opts.dryRun ? [] : opts.packageLockOnly ? [names[3]]
      : attempted ? names.slice(0, position + 1) : names)
    const rolled = write && attempted && position < 7
    assert.deepEqual(received, rolled ? [rollback[position === 0 ? 0 : position < 5 ? 1 : 2]] : [])
    if (rolled && (mask & 4)) {
      assert.equal(result, undo)
    } else if (rejected) {
      assert.equal(result, failed)
    } else if (stopped) {
      assert.equal(result.message, 'process terminated')
      assert.equal(result.signal, signal)
    } else {
      assert.equal(result, undefined)
    }
    if (result) {
      throw result
    }
  } finally {
    handler.process = previous
    source.removeAllListeners()
  }
}

// Use the real three rollback chains. Only the new package bytes and
// lifecycle result are supplied by this isolated fixture.
const disk = (ix, position, strict, scoped, useSignal) => async (Api, effects) => {
  const path = write(resolve('disk-' + ix), { unrelated: { keep: 'untouched' } })
  const dir = write(resolve(path, 'node_modules', scoped ? '@s/item' : 'item'), {
    old: 'previous', node_modules: { dep: { index: 'kept' }, '.bin': { tool: 'shim' } },
  })
  const file = resolve(dir, 'node_modules/dep/index')
  const inode = fs.statSync(file).ino
  const arb = new Api({ path, audit: false, offline: true, ignoreScripts: true, workspacesEnabled: false })
  const source = new EventEmitter()
  const handler = Api === original ? upstream : handling
  const previous = handler.process
  handler.process = source
  const end = new Error('done')
  const failure = Object.assign(new Error('controlled error'), { code: strict ? 'ESTRICTALLOWSCRIPTS' : 'EINSTALL' })
  const unchanged = [{ path: resolve(dir, 'node_modules/dep'), package: { bin: { tool: 'cli' } } }]
  const child = { action: 'CHANGE', actual: { path: dir, binPaths: [] },
    ideal: { path: dir, top: { path } }, unchanged, children: [] }
  arb.diff = { children: [child], leaves: [child], unchanged: [] }
  const key = Api === original ? submit(arb) : Symbol('report')
  try {
    arb[Symbol.for('loadTrees')] = async () => {}
    arb[Symbol.for('diffTrees')] = async () => {}
    arb[Symbol.for('saveIdealTree')] = async () => { throw end }
    arb[Symbol.for(names[2])] = async () => {}
    arb[key] = async () => {}
    arb[Symbol.for(names[4])] = async () => { write(dir, { next: 'installed' }) }
    arb[Symbol.for(names[6])] = async () => { assert.equal(fs.statSync(file).ino, inode) }
    names.forEach((name, i) => {
      const method = i === 3 ? key : Symbol.for(name)
      const run = arb[method].bind(arb)
      arb[method] = async () => {
        await run()
        effects.push([name, snapshot(path)])
        if (position === i) {
          if (useSignal) {
            source.emit('SIGINT')
          } else {
            throw failure
          }
        }
      }
    })
    const before = snapshot(path)
    effects.push(before)
    const task = Api === original ? arb.reify() : install(arb, { createdLinks: new Set() }, () => arb[key]())
    const result = await task.then(() => undefined, error => error === end ? undefined : error)
    const after = snapshot(path)
    effects.push(after)
    if (position < 0) {
      assert.equal(result, undefined)
    } else if (useSignal) {
      assert.equal(result.signal, 'SIGINT')
      assert.equal(result.message, 'process terminated')
    } else {
      assert.equal(result, failure)
    }
    assert.equal(fs.statSync(file).ino, inode)
    if (position >= 0 && position < 7) {
      assert.deepEqual(after, before)
    } else {
      assert(!fs.existsSync(resolve(dir, 'old')))
      assert.equal(fs.readFileSync(resolve(dir, 'next'), 'utf8'), 'installed')
    }
  } finally {
    handler.process = previous
    source.removeAllListeners()
    if (Api === original) {
      fs.renameSync(path, path + '-original')
    }
  }
}

const tests = async (compare, protect) => {
  let ix = 0
  for (let i = -1; i < 8; ++i) {
    for (let mask = 0; mask < 8; ++mask) {
      const { state } = await compare(disk(ix++, i, !!(mask & 1), !!(mask & 2), !!(mask & 4)))
      assert(!state.error)
    }
  }
  for (const opts of [{}, { dryRun: true }, { packageLockOnly: true },
    { dryRun: true, packageLockOnly: true }]) {
    for (const i of opts.dryRun || opts.packageLockOnly ? [3, 5] : names.keys()) {
      for (let mask = 0; mask < 32; ++mask) {
        const { state, effects } = await compare(trial(opts, i, mask))
        assert.equal(effects.at(-1)[0], 'completed')
        const failed = !opts.dryRun && (opts.packageLockOnly ? i === 3 && !!(mask & 2) : !!(mask & 3))
        assert.equal(!!state.error, failed)
      }
    }
  }
  for (const bad of [true, false, 1, [], {}, ['report']]) {
    const { state } = await protect(() => call('arb.reifyPackages', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-packages', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
