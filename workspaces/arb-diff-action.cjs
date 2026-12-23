'use strict'

const { existsSync } = require('node:fs')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.diffAction', null)

// Preserve the early return before reading any bin paths. The remaining
// metadata checks still observe all three sets of fields in order.
const decide = (actual, ideal) => {
  const action = choose(rules.early, {
    ideal: () => ideal, actual: () => actual, bundled: () => ideal.inDepBundle,
    roots: () => ideal.isRoot && actual.isRoot,
    version: () => ideal.version === actual.version,
    patch: () => (ideal.patched?.integrity || null) === (actual.patched?.integrity || null),
    kept: () => !ideal.patchRemoved,
  })
  if (action !== 'inspect') {
    return action || null
  }
  const bins = ideal.binPaths.every(path => existsSync(path))
  const empty = !ideal.integrity && !actual.integrity
  const bothMissing = !ideal.resolved && !actual.resolved
  const equal = ideal.resolved && ideal.resolved === actual.resolved
  const stable = choose(rules.stable, {
    unrecorded: () => empty, bins: () => bins, resolved: () => equal || bothMissing,
    matches: () => ideal.integrity && actual.integrity &&
      require('./provider.cjs').sri.parse(ideal.integrity).match(actual.integrity),
  })
  return stable ? null : rules.change
}

const initialize = (diff, { actual, ideal, filterSet, omit }) => {
  diff.omit = omit
  diff.filterSet = filterSet
  diff.children = []
  diff.actual = actual
  diff.ideal = ideal
  if (diff.ideal) {
    diff.resolved = diff.ideal.resolved
    diff.integrity = diff.ideal.integrity
  }
  diff.action = decide(diff.actual, diff.ideal)
  diff.parent = null
  diff.leaves = []
  diff.unchanged = []
  diff.removed = []
}

module.exports = { initialize, decide }
