'use strict'

const t = require('tap')
const run = require('../vnpm-adapter/workspaces/arb-ideal-tasks.cjs')

t.test('parallelism reserves a slot but always permits one job', async t => {
  t.strictSame(await run([]), [])
  for (const parallelism of [0, 1, 2, 3, 8]) {
    let active = 0
    let peak = 0
    const jobs = Array.from({ length: 6 }, (_, i) => async () => {
      peak = Math.max(peak, ++active)
      if (i % 2 === 0) {
        await new Promise(resolve => setImmediate(resolve))
      }
      // A synchronous return still holds its slot through the first turn.
      await Promise.resolve()
      active--
      return i
    })
    t.strictSame(await run(jobs, parallelism), [0, 1, 2, 3, 4, 5])
    t.equal(peak, Math.min(6, Math.max(1, parallelism - 1)))
  }
})

t.test('preserve the first rejection and drain active jobs', async t => {
  const calls = []
  const fail = reason => () => {
    calls.push(reason)
    return Promise.reject(reason)
  }
  const result = run([fail(false), fail(0), fail(1)], 3)
  const ok = Symbol()
  t.equal(await result.then(() => ok, value => value), false)
  await new Promise(resolve => setImmediate(resolve))
  t.strictSame(calls, [false, 0])
  const error = new Error('first')
  let close
  const pending = new Promise(resolve => { close = resolve })
  const held = run([fail(error), () => pending, fail(2)], 3)
  await t.rejects(held, error)
  await new Promise(resolve => setImmediate(resolve))
  t.equal(calls.at(-1), 2)
  close()
})
