'use strict'

const { call } = require('../../arb-client.cjs')
const { parse } = require('../../arb-spec.cjs')

module.exports = function fromPath (node, edge) {
  const over = !!(edge && edge.overrides && edge.overrides.name === edge.name && edge.overrides.value)
  const virtual = over && !!node.sourceReference
  const resolved = !over && node.resolved ? parse(node.resolved) : null
  const key = call('arb.resolution', ['base', over, virtual, resolved?.type || '', resolved?.fetchSpec || ''])
  return typeof key === 'string' ? key : key.reduce((obj, member) => obj[member], node)
}
