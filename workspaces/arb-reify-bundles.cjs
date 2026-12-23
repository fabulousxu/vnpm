'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { walk } = require('./arb-reify-unpack.cjs')
const { prune } = require('./arb-walk.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const limit = require('./arb-ideal-tasks.cjs')
const rules = call('arb.reifyBundles', null)
const load = Symbol.for('loadBundlesAndUpdateTrees')
const reify = Symbol.for('reifyNode')
const trash = Symbol.for('trashList')
const payload = Symbol.for('bundledPayloadPaths')
const discard = Symbol.for('addNodeToTrashList')
const update = Symbol.for('diffTrees')

const collect = diff => {
  const groups = new Map()
  let max = -1
  walk(diff, item => {
    const node = item.ideal
    let names
    if (!choose(rules.owner, {
      node: () => node, dependency: () => !node.isProjectRoot,
      declared: () => (names = node.package.bundleDependencies), nonempty: () => names.length,
    })) {
      return
    }
    max = Math.max(max, node.depth)
    if (!groups.has(node.depth)) {
      groups.set(node.depth, [node])
    } else {
      groups.get(node.depth).push(node)
    }
  })
  groups.set(rules.max, max)
  return groups
}

const eligible = (arb, node) => choose(rules.active, {
  attached: () => node.root === arb.idealTree, nonRoot: () => node.target !== node.root,
  keep: () => !arb[trash].has(node.path),
})

const transplant = async (arb, state, node) => {
  const reader = new arb.constructor({ ...arb.options, path: node.path })
  const absent = new Set(node.children.keys())
  await reader.loadActual({
    root: node,
    transplantFilter: child => {
      if (!choose(rules.payload, { id: () => child.package._id })) {
        return false
      }
      absent.delete(child.name)
      arb[payload].add(child.path)
      return true
    },
  })
  for (const name of absent) {
    state.bundleMissing.add(node.children.get(name))
  }
}

const removeShadowed = (arb, groups) => {
  const ids = new Map()
  const nodes = [null]
  const order = []
  const mark = node => {
    if (!ids.has(node)) {
      ids.set(node, nodes.length)
      order.push(nodes.length)
      nodes.push(node)
    }
    node.extraneous = true
  }
  for (const owners of groups.values()) {
    if (!Array.isArray(owners)) {
      continue
    }
    for (const owner of owners) {
      for (const name of owner.children.keys()) {
        const node = owner.parent.resolve(name)
        if (node) {
          mark(node)
        }
      }
    }
  }

  // This iterator includes the new entries appended by mark. A cycle
  // can set the flag repeatedly, but cannot enqueue the same object twice.
  for (const id of order) {
    for (const edge of nodes[id].edgesOut.values()) {
      if (edge.to) {
        mark(edge.to)
      }
    }
  }
  const unused = prune({ order, ids, nodes }, () => true, node => { node.extraneous = false })
  for (const node of unused) {
    arb[discard](node)
    node.root = null
  }
}

module.exports = (arb, state, depth, supplied) => {
  const groups = supplied || collect(arb.diff)
  const max = groups.get(rules.max)
  const timer = rules.timer
  if (depth === 0) {
    process.emit('time', 'start', timer)
  }
  let batch
  const phase = choose(rules.phase, {
    past: () => depth > max, none: () => max === -1,
    work: () => (batch = (groups.get(depth) || []).filter(node => eligible(arb, node))).length,
  })
  if (phase === 'prune' || phase === 'finish') {
    if (phase === 'prune') {
      removeShadowed(arb, groups)
      arb[update]()
    }
    process.emit('time', 'end', timer)
    return
  }
  const next = () => arb[load](depth + 1, groups)
  if (phase === 'advance') {
    return next()
  }
  const jobs = batch.map(node => () => {
    state.bundleUnpacked.add(node)
    return arb[reify](node)
  })
  return limit(jobs, undefined, true)
    .then(nodes => settle(nodes.map(node => transplant(arb, state, node))))
    .then(next)
}
