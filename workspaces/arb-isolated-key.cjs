'use strict'

const { createHash } = require('node:crypto')
const { call } = require('./arb-client.cjs')

// Observe each object once, in depth-first order. Encode aliases as
// references into a dense table, including edges back to ancestors.
const rows = start => {
  const ids = new Map()
  const entries = []
  const stack = [{ node: start }]
  while (stack.length) {
    const { node, parent } = stack.pop()
    const seen = ids.has(node)
    if (!seen) {
      ids.set(node, String(entries.length))
    }
    if (parent) {
      parent.push(ids.get(node))
    }
    if (seen) {
      continue
    }
    const name = `${node.packageName}`
    const version = `${node.version}`
    const patch = node.patched ? `${node.patched.integrity}` : null
    const children = []
    entries.push([name, version, `${node.resolved}`, patch, children])
    const deps = (node.dependencies || []).filter(() => true)
    for (let i = deps.length - 1; i >= 0; --i) {
      stack.push({ node: deps[i], parent: children })
    }
  }
  return entries
}

// The host supplies the standard SHAKE256 digest. The sorted input and
// the final store key use the same Lean functions as CLI installation.
const key = node => {
  const text = call('arb.isolatedKey', ['text', rows(node)])
  const digest = createHash('shake256', { outputLength: 16 }).update(text).digest('base64')
  const patch = !!node.patched
  return call('arb.isolatedKey', ['key', `${node.packageName}`, `${node.version}`, patch, digest])
}

module.exports = key
