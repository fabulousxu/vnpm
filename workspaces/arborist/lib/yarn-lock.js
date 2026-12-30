'use strict'

const { dirname } = require('node:path')
const { call } = require('../../arb-client.cjs')
const { reach } = require('../../arb-walk.cjs')
const choose = require('../../arb-decision.cjs')
const consistentResolve = require('./consistent-resolve.js')
const decide = (...args) => call('arb.yarn', args)
const rules = call('arb.yarn', null)
const inactive = Symbol('null')
const compare = new Intl.Collator('en').compare
const priority = new Map(rules.priority.map((key, i) => [key, i]))
const order = (a, b) => (priority.get(a) ?? priority.size) - (priority.get(b) ?? priority.size) ||
  compare(a, b)

// Keep getters and strict identity on the original objects. The same
// property may be observed twice, with a different value on each read.
const lookup = values => {
  let prior
  const read = { found: () => prior }
  for (const key of rules.fields) {
    read['prior:' + key] = () => prior[key]
    read['incoming:' + key] = () => values[key]
    read['equal:' + key] = () => prior[key] === values[key]
  }
  return entry => {
    prior = entry
    return choose(rules.lookup, read)
  }
}

const atom = val => {
  if (typeof val === 'boolean' || typeof val === 'number' || typeof val === 'string') {
    return val
  }
  // Preserve ordinary property errors for values outside the string,
  // number and boolean domain accepted by the writer.
  val.startsWith('true')
  return String(val)
}

const describe = (entry, key) => {
  if (typeof entry[key] === 'object') {
    if (!Object.keys(entry[key]).length) {
      return [key, []]
    }
    const group = entry[key]
    return [key, Object.keys(group).sort(compare).map(k => [k, atom(group[k])])]
  }
  const value = entry[key]
  if (typeof value === 'string') {
    return [key, value]
  }
  return [key, 'literal', key === 'integrity' ? `${value}` : String(JSON.stringify(value))]
}

class YarnLockEntry {
  #specs
  constructor (specs) {
    this.#specs = new Set(specs)
    this.resolved = null
    this.version = null
    this.integrity = null
    this.dependencies = null
    this.optionalDependencies = null
  }

  toString () {
    const specs = [...this.#specs].sort(compare).map(atom)
    const fields = Object.getOwnPropertyNames(this).filter(k => this[k] !== null)
      .sort(order).map(k => describe(this, k))
    return decide('entry', specs, fields)
  }

  addSpec (spec) {
    this.#specs.add(spec)
  }
}

const entryFields = (lock, kind, text, parts) => {
  const split = lock.splitQuoted
  if (split === builtin) {
    return parts
  }
  const result = split.call(lock, text, kind === 'header' ? /, */ : ' ')
  if (kind === 'field' && result.length === 2 && result[0] === 'resolved') {
    result[1] = result[1].replace(/#.*/, '')
  }
  return result
}

class YarnLock {
  static parse (data) {
    return new YarnLock().parse(data)
  }

  static fromTree (tree) {
    return new YarnLock().fromTree(tree)
  }

  constructor () {
    this.entries = null
    this.endCurrent()
  }

  endCurrent () {
    this.current = null
    this.subkey = inactive
  }

  parse (data) {
    this.entries = new Map()
    this.current = null
    const text = /\n$/.test(data) ? String(data) : data + '\n'
    for (const [kind, raw, fields, position, line, content] of decide('scan', text)) {
      if (kind === 'comment') {
        continue
      }
      if (kind === 'blank' || kind === 'header') {
        this.endCurrent()
        if (kind === 'header') {
          const specs = entryFields(this, kind, raw, fields)
          this.current = new YarnLockEntry(specs)
          specs.forEach(key => this.entries.set(key, this.current))
        }
        continue
      }
      if (kind === 'section') {
        this.subkey = raw
        this.current[this.subkey] = {}
        continue
      }
      const nested = kind === 'nested' && this.current && this.current[this.subkey]
      if (nested || (kind === 'field' && this.current)) {
        const pair = entryFields(this, kind, raw, fields)
        if (pair.length === 2) {
          const target = nested ? this.current[this.subkey] : this.current
          target[pair[0]] = pair[1]
          continue
        }
      }
      throw Object.assign(new Error('invalid or corrupted yarn.lock file'), { position, content, line })
    }
    this.endCurrent()
    return this
  }

  splitQuoted (str, delim) {
    return decide('split', str.split(delim))
  }

  toString () {
    const entries = [...new Set(this.entries.values())].map(e => e.toString())
    return decide('file', entries.sort((a, b) => compare(a.replace(/"/g, ''), b.replace(/"/g, ''))))
  }

  fromTree (tree) {
    this.entries = new Map()
    reach([tree], (node, offer) => {
      this.addEntryFromNode(node)
      const children = [...node.children.values(), ...node.fsChildren]
      children.sort((a, b) => a.depth - b.depth || compare(a.name, b.name))
      for (const n of children) {
        offer(n)
      }
    })
    return this
  }

  addEntryFromNode (node) {
    const keys = [...node.edgesIn].map(e => `${node.name}@${e.spec}`).sort(compare)
    const values = this.entryDataFromNode(node)
    const inspect = lookup(values)
    let prior
    const pending = []
    const register = key => {
      prior.addSpec(key)
      this.entries.set(key, prior)
    }
    for (const key of keys) {
      const old = this.entries.get(key)
      const state = inspect(old)
      const step = (prior ? rules.matched : rules.initial)[state]
      switch (step) {
        case 'defer': pending.push(key); break
        case 'append': prior.addSpec(key); break
        case 'adopt':
          prior = old
          pending.forEach(register)
          pending.length = 0
          break
        case 'redirect': register(key); break
        case 'skip': break
      }
    }
    if (prior) {
      Object.assign(prior, values)
    } else {
      const entry = Object.assign(new YarnLockEntry(pending), values)
      pending.forEach(key => this.entries.set(key, entry))
    }
  }

  entryDataFromNode (node) {
    const data = {}
    for (const [source, key] of rules.sources) {
      if (source === 'package') {
        if (node.package[key]) {
          data[key] = node.package[key]
        }
      } else if (node[key]) {
        data[key] = source === 'relative'
          ? consistentResolve(node[key], node.isLink ? dirname(node.path) : node.path, node.root.path, true)
          : node[key]
      }
    }
    return data
  }

  static get Entry () {
    return YarnLockEntry
  }
}

const builtin = YarnLock.prototype.splitQuoted
module.exports = YarnLock
