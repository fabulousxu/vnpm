'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const globalBin = require('./arb-global-bin.cjs')
const optionalSet = require('./arborist/lib/optional-set.js')
const retirePath = require('./arborist/lib/retire-path.js')
const rules = call('arb.reifyFailure', null)
const trash = Symbol.for('trashList')
const add = Symbol.for('addNodeToTrashList')

const mark = (arb, state, node, retire) => {
  const paths = [node.path, ...node.binPaths]
  const moves = state.retiredPaths
  const step = retire ? rules.retire : rules.delete
  process.emit('log', 'silly', 'reify', rules.mark, step.label, paths)
  for (const [index, path] of paths.entries()) {
    const destination = step.move ? retirePath(path) : null
    if (index && arb.options.global && node.globalTop) {
      globalBin.register(arb, state, paths[0], path, destination)
    }
    if (step.move) {
      moves[path] = destination
      arb[trash].add(destination)
    } else {
      arb[trash].add(path)
    }
  }
}

const handle = (arb, node, task) => {
  const observe = choose(rules.observe, { optional: () => node.optional })
  const pending = observe ? task.catch(error => {
    if (choose(rules.rejection, {
      string: () => typeof error?.code === 'string', patch: () => error.code.startsWith(rules.patch),
    })) {
      throw error
    }
    // Compute the whole closure before deactivating any of its nodes.
    for (const item of optionalSet(node)) {
      process.emit('log', 'verbose', 'reify', rules.failure, item.path)
      item.inert = true
      arb[add](item)
    }
  }) : task
  return pending.then(() => node)
}

module.exports = { mark, handle }
