'use strict'

const debug = require('./debug.js')
const choose = require('../../arb-decision.cjs')
const { call } = require('../../arb-client.cjs')

module.exports = tree => tree

debug(() => {
  const rules = call('arb.treeCheck', null)
  module.exports = function checkTree (tree, checkUnreachable = true) {
    const log = [['START TREE CHECK', tree.path]]
    if (!tree.root || !tree.root.inventory) {
      return tree
    }
    const { inventory } = tree.root
    const seen = new Set()
    const fail = (kind, node, via, viaType, dev) => {
      const report = rules.reports[kind]
      const read = {
        node: () => node.path,
        realpath: () => node.realpath,
        location: () => node.location,
        tree: () => tree.path,
        root: () => tree.root.path,
        via: () => via.path,
        viaType: () => viaType,
        otherRoot: () => node.root && node.root.path,
        inventory: () => [...node.inventory.values()].map(n => [n.path, n.location]),
        devEdges: () => dev.map(e => [e.type, e.name, e.spec, e.error]),
      }
      const error = new Error(report.message)
      for (const key of report.fields) {
        error[key] = read[key]()
      }
      error.log = log
      throw error
    }

    const visit = (node, via, viaType) => {
      log.push(['CHECK', node && node.location, via && via.location, viaType,
        'seen=' + seen.has(node), 'promise=' + !!(node && node.then), 'root=' + !!(node && node.isRoot)])
      if (!choose(rules.enter, {
        present: () => node, seen: () => seen.has(node), pending: () => node.then,
      })) {
        return
      }
      seen.add(node)
      let dev
      const issue = choose(rules.test, {
        duplicate: () => node.isRoot && node !== tree.root,
        foreignRoot: () => node.root !== tree.root,
        nonempty: () => !node.isRoot && node.inventory.size !== 0,
        absent: () => !node.isRoot && !inventory.has(node) && !node.dummy,
        development: () => {
          dev = [...node.edgesOut.values()].filter(e => e.dev)
          return !node.isTop && dev.length
        },
        collision: () => node.path === tree.root.path && node !== tree.root && !tree.root.isLink,
        mismatched: () => !node.isLink && node.path !== node.realpath,
      })
      if (issue) {
        fail(issue, node, via, viaType, dev)
      }

      // All three references are read before the first recursive visit.
      const direct = rules.immediate.map(key => node[key])
      rules.immediate.forEach((key, i) => visit(direct[i], node, key))
      log.push(['CHILDREN', node.location, ...node.children.keys()])
      for (const key of rules.groups) {
        const group = key === 'children' ? node[key].values() : node[key]
        for (const other of group) {
          visit(other, node, key)
        }
      }
      log.push(['DONE', node.location])
    }

    visit(tree, tree, 'self')
    if (checkUnreachable) {
      for (const node of inventory.values()) {
        if (choose(rules.dangling, { seen: () => seen.has(node), root: () => node === tree.root })) {
          fail('unreachable', node)
        }
      }
    }
    return tree
  }
})
