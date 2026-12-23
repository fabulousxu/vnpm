'use strict'

const { call } = require('./arb-client.cjs')
const { log } = require('./log.cjs')
const { reach } = require('./arb-walk.cjs')
const relpath = require('./arborist/lib/relpath.js')
const choose = require('./arb-decision.cjs')
const rules = call('arb.workspaceSet', null)
const step = (...args) => call('arb.workspaceSet', args)

const nodes = (tree, workspaces) => {
  const found = []
  const paths = tree.workspaces
  if (!paths) {
    log.warn(rules.section, rules.empty)
    return found
  }
  for (const name of workspaces) {
    const path = paths.get(name)
    if (!path) {
      log.warn(rules.section, step('absent', `${name}`))
      continue
    }
    const key = relpath(tree.realpath, path)
    const node = tree.inventory.get(key)
    if (node) {
      found.push(node)
    } else {
      log.warn(rules.section, step('missing', `${name}`))
    }
  }
  return found
}

const include = (tree, seeds, withRoot) => {
  if (withRoot) {
    for (const edge of tree.edgesOut.values()) {
      if (choose(rules.direct, { external: () => edge.type !== 'workspace', target: () => edge.to })) {
        seeds.push(edge.to)
      }
    }
  }
  const extras = new Set()
  const { order, nodes, ids } = reach(seeds, (node, offer) => {
    for (const edge of node.edgesOut.values()) {
      const dep = edge.to
      if (dep) {
        offer(dep)
        if (dep.isLink) {
          offer(dep.target)
        }
      }
    }
    for (const child of node.children.values()) {
      if (child.extraneous) {
        extras.add(child)
      }
    }
  })
  const tail = []
  for (const child of extras) {
    if (!ids.has(child)) {
      ids.set(child, nodes.length)
      nodes.push(child)
    }
    tail.push(ids.get(child))
  }
  return new Set(step('finish', order, tail).map(id => nodes[id]))
}

const exclude = tree => {
  const selected = new Set()
  const seen = new Set()
  const stack = [tree]
  while (stack.length) {
    const node = stack.pop()
    if (seen.has(node)) {
      continue
    }
    seen.add(node)
    for (const { to } of node.edgesOut.values()) {
      if (!choose(rules.eligible, { target: () => to, ordinary: () => !to.isWorkspace })) {
        continue
      }
      for (const edge of to.edgesIn.values()) {
        if (choose(rules.incoming, { root: () => edge.from.isRoot, selected: () => selected.has(edge.from) })) {
          selected.add(to)
        }
      }
    }
    // Observe adjacency again after the visit. The last child is the
    // first to be visited, including when it is itself a workspace.
    const edges = [...node.edgesOut.values()]
    for (const edge of edges) {
      const child = edge.to
      if (child) {
        stack.push(child)
      }
    }
  }
  return selected
}

module.exports = { nodes, include, exclude }
