'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const Diff = require('./arborist/lib/diff.js')
const rules = call('arb.reifyTrees', null)

const load = (arb, options) => {
  process.emit('time', 'start', rules.load)
  const end = () => process.emit('time', 'end', rules.load)
  const ideal = { ...options }
  const lockOnly = arb.options.packageLockOnly
  ideal.complete = choose(rules.complete, { lockOnly: () => lockOnly }) === 'lock'
    ? lockOnly : arb.options.dryRun

  const actual = { ignoreMissing: true }
  const prepare = () => {
    if (arb.options.global) {
      // Look up requests at filter time, after building the ideal tree.
      actual.global = true
      actual.filter = (node, name) => choose(rules.keep, {
        empty: () => arb.explicitRequests.size === 0,
        nested: () => !node.isProjectRoot,
        edge: () => arb.idealTree.edgesOut.has(name),
        explicit: () => [...arb.explicitRequests].some(edge => edge.name === name),
      })
    }
    return arb.options.global
  }
  const schedule = choose(rules.schedule, { lockOnly: () => arb.options.packageLockOnly, global: prepare })
  if (schedule === 'ideal') {
    return arb.buildIdealTree(ideal).then(end)
  }
  if (schedule === 'serial') {
    return arb.buildIdealTree(ideal).then(() => arb.loadActual(actual)).then(end)
  }
  return Promise.all([arb.loadActual(actual), arb.buildIdealTree(ideal)]).then(end)
}

const filters = (arb, state) => {
  const enabled = arb.options.workspacesEnabled
  const root = choose(rules.includeRoot, {
    disabled: () => !enabled, include: () => arb.options.includeWorkspaceRoot,
    named: () => arb.options.workspaces.length > 0,
  })
  const selected = []
  const add = (tree, name) => {
    const node = tree.children.get(name)
    if (node) {
      selected.push(node)
    }
  }
  if (choose(rules.namedGlobal, { global: () => arb.options.global, requested: () => arb.explicitRequests.size })) {
    const ideal = arb.idealTree.target
    const actual = arb.actualTree.target
    for (const { name } of arb.explicitRequests) {
      add(ideal, name)
      add(actual, name)
    }
    return selected
  }
  if (enabled) {
    for (const name of arb.options.workspaces) {
      add(arb.idealTree, name)
      if (!state.linkedActual) {
        add(arb.actualTree, name)
      }
    }
  }
  if (root) {
    // The flat linked wrapper has a different root identity. Its original
    // tree's targets cannot be passed to Diff.calculate as filter nodes.
    const trees = state.linkedActual ? [arb.idealTree] : [arb.idealTree, arb.actualTree]
    for (const tree of trees) {
      for (const { type, to } of tree.edgesOut.values()) {
        if (choose(rules.fromRoot, { ordinary: () => type !== 'workspace', target: () => to })) {
          selected.push(to)
        }
      }
    }
  }
  return selected
}

const diff = (arb, state) => {
  if (arb.options.packageLockOnly) {
    return
  }
  process.emit('time', 'start', rules.diff)
  const filterNodes = filters(arb, state)
  arb.diff = Diff.calculate({
    omit: state.omit, filterNodes, actual: state.linkedActual || arb.actualTree, ideal: arb.idealTree,
  })
  process.emit('time', 'end', rules.diff)
}

module.exports = { load, diff }
