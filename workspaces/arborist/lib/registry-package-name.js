'use strict'

const { call } = require('../../arb-client.cjs')
const { resolve, recover } = require('../../arb-spec.cjs')
const { trustedSpecName } = require('./release-age-exclude.js')
const valid = require('./dep-valid.js')

const decide = (...args) => call('arb.identity', args)
const snapshots = new WeakMap()

const selection = node => {
  if (snapshots.has(node)) {
    return snapshots.get(node)
  }
  if (!node.edgesIn || typeof node.edgesIn[Symbol.iterator] !== 'function') {
    return null
  }

  const bundled = !!node.inDepBundle
  const input = []
  for (const edge of node.edgesIn) {
    if (!edge.valid) {
      continue
    }
    let spec
    try {
      const conditional = !bundled && !!edge.overrides?.keySpec
      const matches = conditional && !!valid(node, edge.spec, edge.accept, edge.from)
      const key = decide('field', bundled, conditional, matches)
      const requested = edge[key]
      spec = resolve(edge.name, requested)
    } catch (error) {
      recover(error)
      return null
    }
    const name = spec.registry && trustedSpecName(spec)
    if (!name) {
      return null
    }
    const peer = !!edge.peer
    const alias = spec.type === 'alias'
    const ordinary = decide('peer', peer, alias)
    const root = !ordinary && !!(edge.from?.isProjectRoot || edge.from?.isWorkspace)
    input.push([name, root, peer, alias])
  }
  return decide('names', input)
}

// Never expose the array stored under a transformed node. In particular,
// mutating a returned Set must not change a later source-policy decision.
const getRegistryPackageNames = node => {
  const values = selection(node)
  return values && new Set(values)
}

const carryRegistryPackageNames = (from, to) => {
  snapshots.set(to, selection(from))
}

module.exports = { carryRegistryPackageNames, getRegistryPackageNames }
