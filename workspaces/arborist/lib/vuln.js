'use strict'

const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const plan = args => call('arb.reportItem', args)
const rules = plan(null)
const levels = new Map([...rules.levels, [null, -1]])
const order = (a, b) => a.localeCompare(b, 'en')
const cause = item => item.type === rules.indirect ? item.dependency
  : { ...item, versions: undefined, vulnerableVersions: undefined, id: undefined }
const key = item => String(item.source || item)

class Vuln {
  #replacement = true
  #raw = null
  #summary = null

  constructor ({ name, advisory }) {
    this.name = name
    this.via = new Set()
    this.advisories = new Set()
    this.severity = null
    this.effects = new Set()
    this.topNodes = new Set()
    this.nodes = new Set()
    this.fixBlockedByReleaseAge = false
    this.addAdvisory(advisory)
    this.packument = advisory.packument
    this.versions = advisory.versions
  }

  get fixAvailable () { return this.#replacement }

  set fixAvailable (value) {
    this.#replacement = value
    for (const dep of this.via) {
      if (choose(rules.propagate, {
        different: () => dep.fixAvailable !== value,
        never: () => value === false, normal: () => dep.fixAvailable === true,
        object: () => typeof value === 'object', scalar: () => typeof dep.fixAvailable !== 'object',
        minor: () => !dep.fixAvailable.isSemVerMajor,
      })) {
        dep.fixAvailable = value
      }
    }
  }

  get isDirect () {
    for (const node of this.nodes.values()) {
      for (const edge of node.edgesIn) {
        if (choose(rules.direct, { root: () => edge.from.isProjectRoot, workspace: () => edge.from.isWorkspace })) {
          return true
        }
      }
    }
    return false
  }

  testSpec (spec) {
    const range = plan(['spec', spec])
    if (range !== null) {
      for (const version of this.versions) {
        if (typeof version === 'string' && plan(['accepts', range, version]) &&
            !plan(['test', range, this.range, [version]])) {
          return false
        }
      }
    }
    return true
  }

  toJSON () {
    const result = {
      name: this.name, severity: this.severity, isDirect: this.isDirect,
      via: [...this.advisories].map(cause).sort((a, b) => order(key(a), key(b))),
      effects: [...this.effects].map(item => item.name).sort(order),
      range: this.simpleRange, nodes: [...this.nodes].map(node => node.location).sort(order),
      fixAvailable: this.#replacement,
    }
    if (this.fixBlockedByReleaseAge) {
      result.fixBlockedByReleaseAge = this.fixBlockedByReleaseAge
    }
    return result
  }

  addVia (dep) {
    this.via.add(dep)
    dep.effects.add(this)
    this.fixAvailable = this.fixAvailable
  }

  deleteVia (dep) {
    this.via.delete(dep)
    dep.effects.delete(this)
  }

  addAdvisory (item) {
    this.advisories.add(item)
    const level = levels.get(item.severity)
    this.#raw = null
    this.#summary = null
    if (level > levels.get(this.severity)) {
      this.severity = item.severity
    }
  }

  deleteAdvisory (item) {
    this.advisories.delete(item)
    this.severity = null
    this.#raw = null
    this.#summary = null
    for (const remaining of this.advisories) {
      this.addAdvisory(remaining)
    }
    const dependencies = new Set([...this.advisories].map(entry => entry.dependency))
    for (const dep of this.via) {
      if (!dependencies.has(dep.name)) {
        this.deleteVia(dep)
      }
    }
  }

  get range () {
    if (!this.#raw) {
      this.#raw = [...this.advisories].map(item => item.range).join(rules.join)
    }
    return this.#raw
  }

  get simpleRange () {
    if (!choose(rules.cached, { simple: () => this.#summary, same: () => this.#raw === this.#summary })) {
      const versions = [...this.advisories][0].versions
      const [sorted, text] = plan(['simplify', versions, this.range])
      // semver.sort updates the original array, preserving its identity.
      if (sorted.length > 1) {
        sorted.forEach((value, index) => { versions[index] = value })
      }
      this.#raw = this.#summary = text
    }
    return this.#summary
  }

  isVulnerable (node) {
    let version
    const decision = choose(rules.known, {
      member: () => this.nodes.has(node), version: () => (version = node.package.version),
    })
    if (decision === 'test') {
      for (const item of this.advisories) {
        if (item.testVersion(version)) {
          this.nodes.add(node)
          return true
        }
      }
    }
    return decision === 'yes'
  }
}

module.exports = Vuln
