'use strict'

const { call } = require('../../arb-client.cjs')

const string = value => typeof value === 'string' ? value : null

const isReleaseAgeExcluded = (name, patterns) => {
  if (!name || !Array.isArray(patterns) || !patterns.length) {
    return false
  }
  return patterns.some(rule => name === rule ||
    call('arb.age', ['check', string(name), string(rule)]))
}

const trustedSpecName = spec => {
  if (spec) {
    const alias = spec.type === 'alias'
    const registry = !!(alias && spec.subSpec && spec.subSpec.registry)
    const steps = call('arb.age', ['route', alias, registry])
    return steps.reduce((value, key) => value[key], spec)
  }
}

module.exports = { isReleaseAgeExcluded, trustedSpecName }
