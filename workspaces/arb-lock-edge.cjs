'use strict'

const { call } = require('./arb-client.cjs')
const { parse } = require('./arb-spec.cjs')
const choose = require('./arb-decision.cjs')
const consistentResolve = require('./arborist/lib/consistent-resolve.js')
const relpath = require('./arborist/lib/relpath.js')
const rules = call('arb.lockEdge', null)
const decide = (op, input) => call('arb.lockEdge', [op, input])
const mismatch = (left, right) => left && right && left !== right

module.exports = (state, edge, waiting) => {
  if (!choose(rules.active, { yarn: () => state.yarnLock, valid: () => edge.valid })) {
    return
  }
  const node = edge.to
  if (!choose(rules.lookup, {
    resolved: () => node.resolved !== null,
    integrity: () => node.integrity !== null,
    entries: () => state.yarnLock.entries,
    size: () => state.yarnLock.entries.size,
  })) {
    return
  }

  let fixed = null
  if (node.resolved) {
    fixed = decide('file', String(node.resolved))
      ? consistentResolve(node.resolved, node.path, state.path, true) : node.resolved
  }
  const spec = parse(node.name + '@' + edge.spec)
  const entry = state.yarnLock.entries.get(node.name + '@' + edge.spec)
  if (!choose(rules.accepts, {
    entry: () => entry,
    version: () => mismatch(node.version, entry.version),
    integrity: () => mismatch(node.integrity, entry.integrity),
    resolved: () => mismatch(fixed, entry.resolved),
  })) {
    return
  }

  if (choose(rules.rewrite, {
    present: () => entry.resolved,
    default: () => decide('default', String(entry.resolved)),
    registry: () => spec.registry,
  })) {
    entry.resolved = decide('normalize', entry.resolved)
  }
  node.integrity = node.integrity || entry.integrity || null
  node.resolved = node.resolved || consistentResolve(entry.resolved, state.path, node.path) || null
  waiting.set(relpath(state.path, node.path), node)
}
