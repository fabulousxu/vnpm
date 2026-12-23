'use strict'

const t = require('tap')
const EventEmitter = require('node:events')
const install = require('../vnpm-adapter/workspaces/arb-reify-packages.cjs')
const onExit = require('../vnpm-adapter/workspaces/arborist/lib/signal-handling.js')

const names = ['retireShallowNodes', 'createSparseTree', 'loadBundlesAndUpdateTrees', 'report',
  'unpackNewModules', 'moveBackRetiredUnchanged', 'build', 'removeTrash']
const undo = ['rollbackRetireShallowNodes', 'rollbackCreateSparseTree', 'rollbackMoveBackRetiredUnchanged']
const payloads = Symbol.for('bundledPayloadPaths')

t.test('short paths, all actions, stopped actions, rollback errors', async t => {
  const saved = onExit.process
  t.teardown(() => { onExit.process = saved })
  for (let i = -3; i < names.length; ++i) {
    const events = []
    const source = onExit.process = new EventEmitter()
    const state = { createdLinks: new Set(['link']) }
    const arb = { [payloads]: new Set(['file']), options: { dryRun: i === -3, packageLockOnly: i < -1 } }
    const marker = new Error('controlled')
    for (const [j, name] of names.entries()) {
      arb[Symbol.for(name)] = async () => {
        events.push(name)
        t.equal(arb[payloads].size, 0)
        t.equal(state.createdLinks.size, 0)
        if (j === i) {
          source.emit('SIGTERM')
        }
      }
    }
    for (const name of undo) {
      arb[Symbol.for(name)] = async error => {
        events.push(name)
        t.equal(error.signal, 'SIGTERM')
        if (i === 1) {
          throw marker
        }
      }
    }
    const result = await install(arb, state, arb[Symbol.for('report')]).catch(e => e)
    if (i < 0) {
      t.equal(result, undefined)
      t.same(events, i === -3 ? [] : i === -2 ? ['report'] : names)
    } else {
      const expected = names.slice(0, i + 1)
      if (i !== 7) {
        expected.push(undo[i === 0 ? 0 : i < 5 ? 1 : 2])
      }
      t.same(events, expected)
      if (i === 1) {
        t.equal(result, marker)
      } else {
        t.equal(result.signal, 'SIGTERM')
        t.equal(result.message, 'process terminated')
      }
    }
    t.equal(state.createdLinks.size, 0)
    t.equal(arb[payloads].size, 0)
    t.equal(source.listenerCount('SIGTERM'), 0)
  }
})
