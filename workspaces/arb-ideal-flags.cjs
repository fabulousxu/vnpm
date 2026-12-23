'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { disable } = require('./arb-ideal-checks.cjs')
const reset = require('./arborist/lib/reset-dep-flags.js')
const calculate = require('./arborist/lib/calc-dep-flags.js')
const rules = call('arb.idealFlags', null)

const detach = tree => {
  for (const node of tree.inventory.values()) {
    if (node.extraneous) {
      node.parent = null
    }
  }
}

const fix = (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const steps = call('arb.idealFlags', [!!arb.idealTree.meta.loadedFromDisk, !!state.mutateTree,
    !!arb[Symbol.for('flagsSuspect')], !!state.prune])
  for (const step of steps) {
    switch (step) {
      case 'reset': reset(arb.idealTree); break
      case 'calculate': calculate(arb.idealTree); break
      case 'root': arb.idealTree.unsetDepFlags(); break
      case 'prune': detach(arb.idealTree); break
    }
  }
  process.emit('time', 'end', rules.timer)
}

const failures = state => {
  for (const node of state.loadFailures) {
    if (choose(rules.failure, { optional: () => node.optional }) === 'throw') {
      throw node.errors[0]
    }
    disable(node)
  }
}

// An explicit prune repeats detachment independently of automatic pruning.
const prune = async (arb, supplied) => {
  const options = { ...arb.options, ...supplied }
  await arb.buildIdealTree(options)
  detach(arb.idealTree)
  if (!arb.options.workspacesEnabled) {
    const keep = arb.excludeWorkspacesDependencySet(arb.idealTree)
    for (const node of arb.idealTree.inventory.values()) {
      if (choose(rules.excluded, {
        parent: () => node.parent !== null, dependency: () => !node.isProjectRoot,
        outside: () => !keep.has(node), active: () => !node.inert,
      })) {
        arb[Symbol.for('addNodeToTrashList')](node)
      }
    }
  }
  return arb.reify(options)
}

module.exports = { fix, failures, prune }
