'use strict'

const { call } = require('../../arb-client.cjs')
const rules = call('arb.flags', null)

// Read, clear, and immediately expose each property in the order supplied
// by Lean. Keeping the live target accessor is significant for links.
const link = (node, pending, seen) => {
  if (node.target == null) {
    return
  }
  let changed = false
  for (const key of rules.link) {
    if (node.target[key] && !node[key]) {
      node.target[key] = false
      changed = true
    }
  }
  if (changed || !seen.has(node.target)) {
    pending.push(node.target)
  }
}

const descend = (node, pending) => {
  for (const { peer, optional, dev, to } of node.edgesOut.values()) {
    if (!to) {
      continue
    }
    const role = +!!peer + 2 * !!optional + 4 * !!dev
    let changed = false
    for (const [bit, sources, keep] of rules.edge) {
      if (to[bit] && !sources.some(key => node[key]) && !keep[role]) {
        to[bit] = false
        changed = true
      }
    }
    if (changed) {
      pending.push(to)
    }
  }
}

module.exports = (tree, resetRoot = true) => {
  if (resetRoot) {
    tree.unsetDepFlags()
  }
  const pending = [tree]
  const seen = new Set()
  let node
  while ((node = pending.pop())) {
    seen.add(node)
    if (!node[rules.parent]) {
      for (let p = node.resolveParent; p?.[rules.parent]; p = p.resolveParent) {
        p[rules.parent] = false
      }
    }
    if (node.isLink) {
      link(node, pending, seen)
    } else {
      descend(node, pending)
    }
  }
  seen.delete(tree)
  for (const item of seen) {
    if (item[rules.mixed] && rules.trim.some(key => item[key])) {
      item[rules.mixed] = false
    }
  }
}
