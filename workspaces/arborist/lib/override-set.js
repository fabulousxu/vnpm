'use strict'

const { call } = require('../../arb-client.cjs')
const { parse, recover } = require('../../arb-spec.cjs')
const choose = require('../../arb-decision.cjs')
const decide = (...args) => call('arb.overrides', args)
const satisfies = require('../../arb-satisfies.cjs')(decide)
const policy = decide('policy')

// A Map probes the key once and reads it again only on insertion.
// Keep both observations, including identity keys that JSON cannot carry.
const visible = ancestry => {
  const ids = new Map()
  const id = key => {
    if (!ids.has(key)) {
      ids.set(key, ids.size)
    }
    return ids.get(key)
  }
  const seen = new Set()
  const entries = []
  const keys = []
  const visit = rule => {
    const probe = rule.key
    const key = seen.has(probe) ? probe : rule.key
    seen.add(key)
    keys.push([id(probe), id(key)])
    entries.push([key, rule])
  }
  for (const level of ancestry) {
    for (const rule of level.children.values()) {
      visit(rule)
    }
    if (!level.isRoot) {
      visit(level)
    }
  }
  return new Map(decide('visible', keys).map(i => entries[i]))
}

const nodeRule = (rules, node, fallback) => {
  for (const rule of rules.values()) {
    if (choose(policy.node, {
      sameName: () => rule.name === node.name,
      selector: () => satisfies(node.version, rule.keySpec),
      value: () => satisfies(node.version, rule.value),
    })) {
      return rule
    }
  }
  return fallback
}

const accepts = (rule, edge) => {
  let name, raw
  const input = choose(policy.edge, {
    sameName: () => rule.name === edge.name,
    wildcard: () => rule.keySpec === '*',
    raw: () => {
      // Template interpolation converts the second name read before
      // accessing either spec. Keep the raw getter result by identity.
      name = `${edge.name}`
      raw = edge.rawSpec
      return raw
    },
  })
  if (typeof input === 'boolean') {
    return input
  }
  let spec = parse(`${name}@${input === 'rawSpec' ? raw : edge[input]}`)
  const read = {
    alias: () => spec.type === 'alias',
    git: () => spec.type === 'git',
    hasRange: () => spec.gitRange,
    range: () => spec.type === 'range',
    version: () => spec.type === 'version',
  }
  let field = choose(policy.source, read)
  if (field === 'subSpec') {
    spec = spec[field]
    field = choose(policy.target, read)
  }
  return typeof field === 'boolean' ? field : decide('intersection', spec[field], rule.keySpec)
}

// Failures in user getters and coercion defer the comparison, even
// when their code resembles an API failure. Transport errors from
// the parser itself must propagate.
const argument = (rule, value) => {
  let input
  try {
    input = `${rule.name}@${value}`
  } catch {
    return undefined
  }
  try {
    return parse(input)
  } catch (error) {
    recover(error)
    return undefined
  }
}

const incompatible = (first, second) => {
  let firstValue, secondValue
  const compare = choose(policy.comparePair, {
    present: () => second,
    same: () => first === second,
    equal: () => first.isEqual(second),
    reference: () => {
      firstValue = first.value
      secondValue = second.value
      return firstValue.startsWith('$')
    },
    otherReference: () => secondValue.startsWith('$'),
  })
  if (!compare) {
    return false
  }
  const a = argument(first, firstValue)
  const b = a && argument(second, secondValue)
  if (!b || !decide('conflict', a.type, a.fetchSpec || '', b.type, b.fetchSpec || '')) {
    return false
  }
  try {
    process.emit('log', 'silly', 'Found conflicting override rules', {
      package: first.name, first: firstValue, second: secondValue,
    })
    return true
  } catch {
    // Upstream treats a throwing observer here as an inconclusive check.
    return false
  }
}

const contains = (set, wanted) => {
  for (let current = set; current; current = current.parent) {
    if (current.isEqual(wanted)) {
      return true
    }
  }
  return false
}

class OverrideSet {
  constructor ({ overrides, key, parent }) {
    this.parent = parent
    this.children = new Map()
    const table = typeof overrides === 'string' ? { '.': overrides } : overrides
    if (table['.'] === '') {
      table['.'] = '*'
    }
    if (parent) {
      const parsed = parse(key)
      if (!parsed.name) {
        throw new Error('Override without name: ' + key)
      }
      this.name = parsed.name
      parsed.name = ''
      this.key = key
      this.keySpec = parsed.toString()
      this.value = table['.'] || this.keySpec
    }
    for (const [name, data] of Object.entries(table)) {
      if (name !== '.') {
        const child = new OverrideSet({ overrides: data, key: name, parent: this })
        this.children.set(child.key, child)
      }
    }
  }

  childrenAreEqual (other) {
    if (this.children.size !== other.children.size) {
      return false
    }
    for (const [key] of this.children) {
      if (!choose(policy.child, {
        present: () => other.children.has(key),
        value: () => this.children.get(key).value === other.children.get(key).value,
        children: () => this.children.get(key).childrenAreEqual(other.children.get(key)),
      })) {
        return false
      }
    }
    return true
  }

  isEqual (other) {
    const action = choose(policy.equality, {
      same: () => this === other,
      present: () => other,
      key: () => this.key === other.key,
      value: () => this.value === other.value,
      children: () => this.childrenAreEqual(other),
      parent: () => this.parent,
      otherParent: () => other.parent,
    })
    return action === 'parents' ? this.parent.isEqual(other.parent) : action
  }

  getEdgeRule (edge) {
    for (const rule of this.ruleset.values()) {
      if (accepts(rule, edge)) {
        return rule
      }
    }
    return this
  }

  getNodeRule (node) {
    return nodeRule(this.ruleset, node, this)
  }

  getMatchingRule (node) {
    return nodeRule(this.ruleset, node, null)
  }

  * ancestry () {
    let current = this
    while (current) {
      yield current
      current = current.parent
    }
  }

  get isRoot () {
    return !this.parent
  }

  get ruleset () {
    return visible(this.ancestry())
  }

  static findSpecificOverrideSet (first, second) {
    const action = choose(policy.specificity, {
      inside: () => contains(second, first),
      outside: () => contains(first, second),
      conflict: () => this.haveConflictingRules(first, second),
    })
    switch (action) {
      case 'first': return first
      case 'second': return second
      case 'common': return this.findCommonAncestor(first, second)
      default:
        process.emit('log', 'silly', 'Conflicting override sets', first, second)
        return undefined
    }
  }

  static findCommonAncestor (first, second) {
    const candidates = [...first.ancestry()]
    for (const level of second.ancestry()) {
      const match = candidates.find(entry => entry.isEqual(level))
      if (match) {
        return match
      }
    }
    return null
  }

  static doOverrideSetsConflict (first, second) {
    return this.findSpecificOverrideSet(first, second) === undefined &&
      this.haveConflictingRules(first, second)
  }

  static haveConflictingRules (first, second) {
    const left = first.ruleset
    const right = second.ruleset
    for (const [key, a] of left) {
      const b = right.get(key)
      if (incompatible(a, b)) {
        return true
      }
    }
    return false
  }
}

module.exports = OverrideSet
