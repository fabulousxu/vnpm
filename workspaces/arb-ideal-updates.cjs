'use strict'

const { lstat, readlink } = require('node:fs/promises')
const { resolve, dirname } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { entriesIn, visible, installed } = require('./arb-actual-paths.cjs')
const decide = args => call('arb.idealUpdates', args)
const rules = decide(null)
const named = Symbol.for('updateNames')
const all = Symbol.for('updateAll')

const dependents = (arb, state, node) => {
  for (const edge of node.edgesIn) {
    arb.addTracker('idealTree', edge.from.name, edge.from.location)
    state.depsQueue.push(edge.from)
  }
}

// Keep this part synchronous. All workspace queues are visited in order
// before the first asynchronous installation operation can complete.
const queue = (arb, state) => {
  if (choose(rules.enqueue, {
    local: () => !arb.options.global, names: () => arb[named].length,
  })) {
    for (const node of arb.idealTree.inventory.values()) {
      if (choose(rules.affected, {
        named: () => arb[named].includes(node.name), nested: () => !node.isTop,
        outside: () => !node.inDepBundle,
      })) {
        dependents(arb, state, node)
      }
    }
  }
  return choose(rules.scan, {
    global: () => arb.options.global, all: () => arb[all], names: () => arb[named].length,
  })
}

const globals = async (arb, tree) => {
  const dir = resolve(arb.path, installed)
  const updates = []
  const entries = await entriesIn(dir).catch(() => [])
  for (const name of visible(true, entries)) {
    const requested = arb[named].includes(name)
    if (choose(rules.include, { all: () => arb[all], named: () => requested })) {
      if (requested) {
        updates.push(name)
      }
      const path = resolve(dir, name)
      const stat = await lstat(path).catch(() => null)
      if (choose(rules.link, { exists: () => stat, symbolic: () => stat.isSymbolicLink() })) {
        const target = await readlink(path)
        tree.package.dependencies[name] = decide([resolve(dirname(path), target)])
      } else {
        tree.package.dependencies[name] = decide([])
      }
    }
  }
  return updates
}

module.exports = { dependents, queue, globals }
