'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const tracker = require('../../workspaces/arborist/lib/tracker.js')

const sequence = (ops, action = '') => (mixin, events) => {
  class Parent {
    constructor (tag) { this.tag = tag }
  }
  const Implementation = mixin(Parent)
  const obj = new Implementation(7)
  const mutation = []
  let fired = false
  const receive = (name, payload) => {
    events.push([name, payload])
    if (fired) {
      return
    }
    fired = true
    if (action === 'throw') {
      throw new Error('listener failure')
    }
    if (action === 'insert') {
      obj.addTracker('a', 'inside', 'cb')
    }
    if (action === 'finish') {
      obj.finishTracker('a')
    }
  }
  process.on('progress', receive)
  try {
    for (const op of ops) {
      events.push(['call', op])
      const [add, ...args] = op
      try {
        const result = obj[add ? 'addTracker' : 'finishTracker'](...args)
        mutation.push(['value', result])
      } catch (err) {
        mutation.push(['error', err.constructor.name, err.message, Object.entries(err)])
      }
    }
  } finally {
    process.off('progress', receive)
  }
  return [Implementation.name, Object.getOwnPropertyNames(Implementation.prototype),
    obj.addTracker.length, obj.finishTracker.length, obj instanceof Parent, obj.tag, mutation]
}

const tests = async (compare, protect) => {
  const start = [true, 'a']
  const add = [true, 'a', 'x']
  const finish = [false, 'a']
  const done = [false, 'a', 'x']
  const ops = [start, add, finish, done, [true, 'a', 'label', 'x'], [false, 'a', 'other', 'x'],
    [true, 'a', 'y'], [false, 'a', 'y']]
  for (const a of ops) {
    for (const b of ops) {
      for (const c of ops) {
        for (const d of ops) {
          await compare(sequence([start, a, b, c, d, done, finish, start]))
        }
      }
    }
  }
  for (const key of [undefined, null, 0, 1, false, true, '', 'work', 'a', 'a:x', 'x.y', '[', '名', {}, ['array']]) {
    for (const sub of [null, '', false, 0, 'a:x', '名', true, {}]) {
      const begin = [true, key]
      const end = [false, key]
      const extend = [true, key, sub]
      const tick = [false, key, sub]
      for (const w of [[begin, extend, tick, end], [extend, end, begin, extend, end, tick],
        [begin, extend, begin, end, begin, extend, tick, end]]) {
        await compare(sequence(w))
      }
    }
  }
  for (const action of ['throw', 'insert', 'finish']) {
    for (const a of ops) {
      for (const b of ops) {
        await compare(sequence([start, a, b, add, done, finish, start, add, done, finish], action))
      }
    }
  }
  await compare(sequence([start, add, [true, 'a', 'a:x'], finish, start, add, done, finish]))
  const jobs = Array.from({ length: 250 }, (_, i) => 'item-' + i)
  await compare(sequence([start, ...jobs.map(k => [true, 'a', k]),
    ...jobs.reverse().map(k => [false, 'a', k]), finish]))
  for (const data of [{}, [], ['step', 1], ['advance', -1, 1], ['advance', 1, 0],
    ['advance', 0, 9007199254740991], ['error', 'id', 'unknown'], ['bad', 1, 2]]) {
    const { state } = await protect(() => call('arb.tracker', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-tracker', 'tracker', tracker, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
