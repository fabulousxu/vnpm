'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const mark = Symbol.for('addNodeToTrashList')
const trash = Symbol.for('trashList')
const retire = Symbol.for('retireShallowNodes')
const undo = Symbol.for('rollbackRetireShallowNodes')
const rename = Symbol.for('renamePath')

const trial = (mask, mode) => async (Api, trace) => {
  const arb = new Api({ offline: true })
  const keys = ['ADD', 'CHANGE', 'REMOVE', null]
  const node = n => ({ path: '/tree/node_modules/' + n, binPaths: ['/tree/node_modules/.bin/shared'] })
  const changes = [node('a'), node('b'), node('a')].map((actual, i) => ({
    get action () { trace.push(['action', i]); return keys[(mask >> (i * 2)) & 3] },
    get actual () { trace.push(['actual', i]); return actual },
  }))
  const old = arb[mark]
  arb[mark] = function (item, flag) {
    trace.push(['mark', this === arb, item.path, flag])
    if (mode.sync) {
      throw new Error('cannot mark')
    }
    return old.call(this, item, flag)
  }
  arb.diff = { children: changes }
  const failed = []
  const schedule = (phase, reject) => {
    const steps = []
    arb[rename] = function (from, to) {
      trace.push([phase, this === arb, from, to, [...arb[trash]]])
      return new Promise((resolve, fail) => {
        const i = steps.length
        steps.push(() => {
          trace.push(['settle', phase, i])
          if (reject & (1 << i)) {
            const error = new Error(phase + '-' + i)
            failed.push(error)
            fail(error)
          } else {
            resolve(i)
          }
        })
      })
    }
    return () => {
      for (const settle of mode.reverse ? steps.reverse() : steps) {
        settle()
      }
    }
  }
  const timer = (event, key) => trace.push([event, key])
  process.on('time', timer)
  try {
    const done = schedule('start', mode.fail)
    let promise
    try {
      promise = arb[retire]()
    } catch (error) {
      trace.push(['sync', error.message])
      return
    }
    trace.push(['started', promise instanceof Promise])
    done()
    const status = await promise.catch(e => [e.message, failed.indexOf(e)])
    trace.push(['complete', status])
    const fault = Object.assign(new Error('trigger'), { code: mode.strict ? 'ESTRICTALLOWSCRIPTS' : 'OTHER' })
    const previous = new Error('earlier', { cause: new Error('cleanup') })
    const failures = mode.errors ? [previous] : []
    const ready = schedule('reverse', mode.undo)
    const undoing = arb[undo](fault, failures)
    ready()
    const result = await undoing.catch(e => e)
    trace.push([result === fault, result instanceof AggregateError, result.cause === fault,
      result.message, result.code, result.errors?.map(e => [e === previous, e.message, failed.indexOf(e.cause)]),
      failures.map(e => e.message)])
    arb.diff = { children: [] }
    arb[rename] = () => { throw new Error('stale move') }
    await arb[retire]()
    assert.equal(await arb[undo](fault).catch(e => e), fault)
    return [...arb[trash]]
  } finally {
    process.off('time', timer)
  }
}

const tests = async (compare, protect) => {
  for (const mode of [{}, { sync: true }, { reverse: true, fail: 7, undo: 5 },
    { strict: true, undo: 7, fail: 6 }, { reverse: true, strict: true, undo: 3, errors: true },
    { undo: 3, errors: true }]) {
    for (let i = 0; i < 64; i++) {
      const { state } = await compare(trial(i, mode))
      assert(!state.error)
    }
  }
  for (const bad of [true, 8, [], [null], [['a']], [['a', 'b'], 0], {}, 'moves']) {
    const { state } = await protect(() => call('arb.reifyRetire', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-retire', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
