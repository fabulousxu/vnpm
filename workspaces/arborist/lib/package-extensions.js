'use strict'

const { canonicalHash, canonicalStringify } = require('../../arb-canonical.cjs')
const { parseSelector, rangeMatches, compile, EXTENSION_FIELDS } = require('../../arb-selectors.cjs')
const { wouldMatch, match } = require('../../arb-match.cjs')
const { applyRule } = require('../../arb-apply.cjs')

class PackageExtensions {
  constructor (raw) {
    this.raw = raw
    this.present = raw !== undefined
    this.selectors = this.present ? compile(raw) : []
    this.hash = this.present ? canonicalHash(raw) : null
  }

  wouldMatch (name, version) {
    return wouldMatch(this.selectors, name, version)
  }

  match (name, version) {
    return match(this.selectors, name, version)
  }

  apply (pkg) {
    if (!this.present || !this.selectors.length || !pkg?.name) {
      return null
    }
    const rule = this.match(pkg.name, pkg.version)
    return rule ? applyRule(pkg, rule) : null
  }
}

module.exports = Object.assign(PackageExtensions, {
  PackageExtensions, parseSelector, rangeMatches, canonicalHash, canonicalStringify, EXTENSION_FIELDS,
})
