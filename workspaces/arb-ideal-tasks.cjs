'use strict'

const { availableParallelism } = require('node:os')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.idealTasks', null)
const workers = availableParallelism()

// The two host queues contain Promise-returning jobs. Reject the caller
// immediately on the first error (including a falsy one), but allow work
// already in flight to release its slots in the original microtask order.
module.exports = (queue, parallelism = workers) => new Promise((resolve, reject) => {
  const width = call('arb.idealTasks', [parallelism, queue.length])
  const results = []
  let cursor = 0
  let active = 0
  let failed = false
  const launch = () => {
    const index = cursor++
    active++
    const job = queue[index]
    job().then(value => {
      active--
      results[index] = value
    }, error => {
      active--
      if (!failed) {
        failed = true
        reject(error)
      }
    }).then(() => {
      const action = choose(rules.refill, {
        failed: () => failed, idle: () => !active, pending: () => cursor < queue.length,
      })
      if (action === 'run') {
        launch()
      } else if (action === 'resolve') {
        resolve(results)
      }
    })
  }
  if (!width) {
    resolve(results)
  }
  for (let i = 0; i < width; i++) {
    launch()
  }
})
