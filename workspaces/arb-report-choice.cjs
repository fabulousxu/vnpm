'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { applySelection, settings } = require('./pack-pick.cjs')
const { isReleaseAgeExcluded } = require('./arborist/lib/release-age-exclude.js')
const step = args => call('arb.reportChoice', args)
const rules = step(null)
const target = spec => call('arb.reportItem', ['spec', spec])

// Keep the caller's package and Date objects. Only a successful forced
// selection can introduce a new object with isSemVerMajor.
const select = (stage, doc, spec, options) =>
  applySelection(doc, options, step([stage, doc, spec, options.avoid, settings(options)]))

const fix = (item, spec, options) => {
  let range
  const mode = choose(rules.route, {
    restricted: () => item.testSpec(spec), registry: () => (range = target(spec)) !== null,
  })
  if (mode !== 'choose') {
    return mode === 'normal'
  }
  try {
    const { _isSemVerMajor: isSemVerMajor, version, name } =
      select('force', item.packument, range, { ...options, before: null, avoid: item.range, avoidStrict: true })
    return { name, version, isSemVerMajor }
  } catch {
    return false
  }
}

const window = (item, spec, options) => {
  const { before, minReleaseAgeExclude } = options
  if (!choose(rules.limited, {
    cutoff: () => before, included: () => !isReleaseAgeExcluded(item.name, minReleaseAgeExclude),
  })) {
    return false
  }
  const range = target(spec) ?? spec
  const { version } = select('unrestricted', item.packument, range, { ...options, before: null, avoid: item.range })
  let pkg
  let missing = false
  try {
    pkg = select('window', item.packument, range, { ...options, avoid: item.range })
  } catch {
    missing = true
  }
  return choose(rules.blocked, { missing: () => missing, avoid: () => pkg._shouldAvoid })
    ? { version, before } : false
}

module.exports = { fix, window }
