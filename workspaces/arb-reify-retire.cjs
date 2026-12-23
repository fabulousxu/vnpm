'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const rules = call('arb.reifyRetire', null)
const mark = Symbol.for('addNodeToTrashList')
const rename = Symbol.for('renamePath')

const selected = diff => choose(rules.retire, {
  change: () => diff.action === rules.actions[0],
  remove: () => diff.action === rules.actions[1],
})

const strict = error => choose(rules.report, { strict: () => error?.code === rules.strict })
const failure = (operation, path, cause) => new Error(rules[operation] + path, { cause })

const aggregate = (failures, cause) => {
  const lines = failures.map(e => [String(e.message), String(e.cause.message)])
  const message = call('arb.reifyRetire', lines)
  return Object.assign(new AggregateError(failures, message, { cause }), { code: rules.code })
}

// First register every original path and every bin, including collisions.
// Start the moves only once the table is complete. The earliest failed
// input is reported after every outstanding operation has settled.
const start = (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const moves = state.retiredPaths = {}
  state.retiredObstacles = new Map()
  for (const child of arb.diff.children) {
    if (selected(child)) {
      arb[mark](child.actual, true)
    }
  }
  process.emit('log', 'silly', 'reify', rules.moves, moves)
  const tasks = Object.entries(moves).map(([from, to]) => arb[rename](from, to))
  return settle(tasks).then(() => process.emit('time', 'end', rules.timer))
}

const rollback = (arb, state, error, failures) => {
  process.emit('time', 'start', rules.undo)
  const tasks = Object.entries(state.retiredPaths).map(([original, retired]) =>
    arb[rename](retired, original).catch(cause => {
      if (strict(error)) {
        failures.push(failure('restore', original, cause))
      }
    }))
  return Promise.all(tasks)
    .then(() => process.emit('time', 'end', rules.undo))
    .then(() => {
      if (choose(rules.outcome, { failures: () => failures.length }) === 'aggregate') {
        throw aggregate(failures, error)
      }
      throw error
    })
}

module.exports = { selected, strict, failure, aggregate, start, rollback }
