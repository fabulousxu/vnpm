'use strict'

// build-ideal-tree.js inflate and post-placement prefetch use the same
// promise-call-limit default. Drive the completion order without a timer.
const assert = require('node:assert/strict')
const { availableParallelism } = require('node:os')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/arborist/build-ideal-tree.js'))
const { callLimit } = ref('promise-call-limit')
const native = require('../../workspaces/arb-ideal-tasks.cjs')
const original = (tasks, cores) => callLimit(tasks, cores === undefined ? {} : { limit: Math.max(1, cores - 1) })

const session = (cores, size, policy, fail) => async (api, effects) => {
  const limit = Math.max(1, (cores ?? availableParallelism()) - 1)
  const pending = new Map()
  const values = Array.from({ length: size }, (_, id) => ({ id }))
  const errors = [false, undefined, 0, new Error('test'), null]
  let starts = 0
  const tasks = values.map((v, i) => () => {
    assert.equal(i, starts++)
    assert(pending.size < limit)
    effects.push(['start', i])
    return new Promise((resolve, reject) => {
      pending.set(i, () => {
        pending.delete(i)
        effects.push(['finish', i])
        if (fail === i || (fail >= 0 && i > fail && i % 2)) {
          reject(errors[i % errors.length])
        } else {
          resolve(v)
        }
      })
    })
  })
  let result
  api(tasks, cores).then(list => {
    assert.equal(list.length, values.length)
    for (const [i, value] of list.entries()) {
      assert.equal(value, values[i])
    }
    effects.push(['success', list.length])
    result = 'done'
  }, error => {
    const index = errors.indexOf(error)
    assert(index >= 0)
    effects.push(['failure', index])
    result = 'failure'
  })
  assert.equal(starts, Math.min(size, limit))
  for (let i = 0; i <= size; i++) {
    const jobs = [...pending.values()]
    if (policy === 0) {
      jobs[0]?.()
    } else if (policy === 1) {
      jobs.at(-1)?.()
    } else {
      for (const job of jobs.reverse()) {
        job()
      }
    }
    await Promise.resolve()
    effects.push(['tick', i])
    await Promise.resolve()
    effects.push(['turn', i])
  }
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(pending.size, 0)
  assert.equal(result, fail >= 0 && fail < size ? 'failure' : 'done')
  return [result, starts]
}

const tests = async (compare, protect) => {
  for (const size of [0, 1, 2, 3, 5, 7, 11, 16]) {
    for (const cores of [0, 1, 2, 3, 4, 5, 9, 17, undefined]) {
      for (const policy of [0, 1, 2]) {
        for (const fail of [-1, 0, 1, 2, 3, 4, size - 1]) {
          await compare(session(cores, size, policy, fail))
        }
      }
    }
  }
  for (const fail of [-1, 0, 3]) {
    await compare(session(undefined, availableParallelism() + 4, 2, fail))
  }
  for (const entry of [false, 1, {}, [], [2], [2, -1], [-1, 2], [1.5, 2], [2, '1']]) {
    const { state } = await protect(() => call('arb.idealTasks', entry))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-tasks', 'ideal-tasks', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
