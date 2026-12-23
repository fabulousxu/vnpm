'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { rm: remove } = require('./arborist/lib/add-rm-pkg-deps.js')
const updates = require('./arb-ideal-updates.cjs')
const report = require('./arb-ideal-report.cjs')
const { add } = require('./arb-ideal-add.cjs')
const rules = call('arb.idealRequests', null)
const resolved = Symbol.for('resolvedAdd')
const nonempty = value => choose(rules.nonempty, {
  present: () => value, length: () => value.length,
})

const apply = async (arb, state, tree, options) => {
  const globals = updates.queue(arb, state) ? await updates.globals(arb, tree) : []
  if (report.active(arb)) {
    await report.queue(arb, state, options)
  }

  const { add: additions, rm } = options
  if (nonempty(rm)) {
    remove(tree.package, rm)
    for (const name of rm) {
      state.requests.add({ from: tree, name, action: rules.delete })
    }
  }
  if (nonempty(additions)) {
    await add(arb, state, tree, options)
  }
  // Reassignment creates new edge objects. Keep the just-created edges
  // in the public request set, never the instances from the old package.
  if (choose(rules.refresh, {
    add: () => additions, added: () => additions.length,
    remove: () => rm, removed: () => rm.length, global: () => arb.options.global,
  })) {
    tree.package = tree.package
  }
  for (const spec of arb[resolved]) {
    if (choose(rules.belongs, { same: () => spec.tree === tree })) {
      state.requests.add(tree.edgesOut.get(spec.name))
    }
  }
  for (const name of globals) {
    state.requests.add(tree.edgesOut.get(name))
  }
  state.depsQueue.push(tree)
}

module.exports = async (arb, state, options) => {
  process.emit('time', 'start', rules.timer)
  const tree = arb.idealTree.target
  let nodes
  const targets = choose(rules.targets, {
    workspaces: () => arb.options.workspaces.length,
    root: () => {
      nodes = arb.workspaceNodes(tree, arb.options.workspaces)
      return arb.options.includeWorkspaceRoot
    },
  })
  if (targets === 'project') {
    await apply(arb, state, tree, options)
  } else {
    if (targets === 'both') {
      nodes.push(tree)
    }
    await Promise.all(nodes.map(node => apply(arb, state, node, options)))
  }
  process.emit('time', 'end', rules.timer)
}
