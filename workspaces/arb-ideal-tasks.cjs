'use strict'

const { availableParallelism } = require('node:os')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.idealTasks', null)
const workers = availableParallelism()

// The ideal tree rejects on the first failure. Bundle loading waits
// until the last active job settles. Keep a separate flag for falsy
// rejections and use the same microtask order for both queues.
module.exports = (queue, parallelism = workers, late = false) => new Promise((resolve, reject) => {
  const width = call('arb.idealTasks', [parallelism, queue.length])
  const results = []
  let cursor = 0
  let active = 0
  let failed = false
  let first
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
        first = error
        if (!late) {
          reject(first)
        }
      }
    }).then(() => {
      const action = choose(rules.refill, {
        failed: () => failed, idle: () => !active, pending: () => cursor < queue.length,
      })
      if (action === 'run') {
        launch()
      } else if (action === 'stop' && late) {
        reject(first)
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
