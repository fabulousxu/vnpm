'use strict'

const { createHash } = require('node:crypto')
const { call } = require('./arb-client.cjs')
const step = args => call('arb.reportRange', args)
const rules = step(null)

class Advisory {
  #source
  #document = null
  #updated = false
  #summary
  #versions = new Map()
  #requests = new Map()

  constructor (name, source) {
    this.source = source.id
    this.#source = source
    this.name = name
    if (!source.name) {
      source.name = name
    }
    this.dependency = source.name
    const direct = this.type === rules.direct
    this.title = direct ? source.title : `Depends on vulnerable versions of ${source.name}`
    this.url = direct ? source.url : null
    this.severity = source.severity || 'high'
    this.versions = []
    this.vulnerableVersions = []
    this.cwe = source.cwe
    this.cvss = source.cvss
    this.range = direct ? source.vulnerable_versions || '*' : null
    this.id = createHash('sha512').update(JSON.stringify([name, this.source])).digest('base64')
  }

  get type () { return this.dependency === this.name ? rules.direct : rules.indirect }
  get updated () { return this.#updated }
  get packument () { return this.#document }

  #child () {
    return this.type === rules.direct ? null : this.#source.#summary
  }

  load (cached, packument) {
    if (!cached || typeof cached !== 'object') {
      throw new TypeError('invalid cached data, expected object')
    }
    if (!packument || typeof packument !== 'object') {
      throw new TypeError('invalid packument data, expected object')
    }
    if (cached.id && cached.id !== this.id) {
      throw Object.assign(new Error('loading from incorrect cache entry'), { expected: this.id, actual: cached.id })
    }
    if (packument.name !== this.name) {
      throw Object.assign(new Error('loading from incorrect packument'), { expected: this.name, actual: packument.name })
    }
    if (this.#document) {
      throw new Error('advisory object already loaded')
    }
    const reuse = !this.range || (cached.range && cached.range === this.range)
    const previous = reuse && cached.versions ? cached.versions : this.versions
    const copy = reuse && cached.id ? { ...cached, versions: previous.slice() } : {}
    // Restore the data fields of a reusable record. Missing fields
    // retain the constructor's values and an explicit null is observable.
    for (const field of ['source', 'title', 'url', 'severity', 'cwe', 'cvss']) {
      if (Object.hasOwn(copy, field)) {
        this[field] = copy[field]
      }
    }
    this.#document = packument
    // New releases first extend the caller's array. Removing old releases
    // and sorting produce a distinct array for the loaded object.
    const keys = Object.keys(packument.versions || {})
    const known = new Set(previous)
    for (const version of keys) {
      if (!known.has(version)) {
        previous.push(version)
      }
    }
    const present = new Set(keys)
    this.versions = previous.filter(version => present.has(version))
    let packet
    try {
      const input = { ...this.#source, id: this.source, title: this.title, url: this.url,
        severity: this.severity, cwe: this.cwe, cvss: this.cvss }
      packet = step(['load', this.name, this.id, input, packument, copy, this.#child()])
    } catch (error) {
      if (Object.hasOwn(error, 'updated')) {
        this.#updated = error.updated
        delete error.updated
      }
      throw error
    }
    const [result, summary, observed] = packet
    this.versions = result.versions
    this.vulnerableVersions = result.vulnerableVersions
    this.range = result.range
    this.#updated = summary[3]
    this.#summary = summary
    this.#versions = new Map(observed)
    return this
  }

  testVersion (version, spec = null) {
    const key = String(version)
    if (this.#versions.has(key)) {
      return this.#versions.get(key)
    }
    const marked = this.vulnerableVersions.includes(key)
    const result = marked || step(['test', this.#child(), this.range || '', key,
      this.#document?.versions?.[key], spec])
    if (!marked && result) {
      this.vulnerableVersions.push(key)
    }
    this.#versions.set(key, result)
    return result
  }

  testSpec (spec) {
    if (!this.#requests.has(spec)) {
      this.#requests.set(spec, !this.versions.some(version =>
        step(['matches', spec, version]) && !this.testVersion(version)))
    }
    return this.#requests.get(spec)
  }
}

module.exports = Advisory
