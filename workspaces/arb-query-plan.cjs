'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { parse } = require('./arb-spec.cjs')
const rules = call('arb.queryPlan', null)
const compare = new Intl.Collator('en').compare

const reachesType = (node, type, seen = new Set()) => {
  for (const edge of node.edgesIn) {
    if (seen.has(edge)) {
      continue
    }
    seen.add(edge)
    if (choose(rules.inherited, {
      kind: () => edge.type === type, flag: () => edge.from[type],
      up: () => reachesType(edge.from, type, seen),
    })) {
      return true
    }
  }
  return false
}
const childOf = (node, parents) => {
  for (const parent of parents) {
    const owner = parent.isLink ? parent.target : parent
    if (choose(rules.direct, { top: () => node.isTop, parent: () => node.resolveParent === owner })) {
      for (const link of node.linksIn) {
        if (choose(rules.fromLink, { parent: () => link.parent === owner, outside: () => !node.isInStore })) {
          return true
        }
      }
    }
    for (const edge of node.edgesIn) {
      if (edge && edge.from === owner) {
        return true
      }
    }
  }
  return false
}
const below = (node, parents, seen = new Set()) => {
  if (childOf(node, parents)) {
    return true
  }
  if (node.isTop && node.resolveParent && below(node.resolveParent, parents)) {
    return true
  }
  for (const edge of node.edgesIn) {
    if (seen.has(edge)) {
      continue
    }
    seen.add(edge)
    if (edge && edge.from && below(edge.from, parents, seen)) {
      return true
    }
  }
  for (const link of node.linksIn) {
    if (below(link, parents, seen)) {
      return true
    }
  }
  return false
}

const combine = {
  replace: (prior, next) => next,
  child: (prior, next) => next.filter(n => childOf(n, prior)),
  descendant: (prior, next) => next.filter(n => below(n, prior)),
  sibling (prior, next) {
    const parents = new Set()
    for (const node of prior) {
      for (const edge of node.edgesIn) {
        parents.add(edge.from)
      }
    }
    return next.filter(n => !prior.includes(n) && childOf(n, parents))
  },
}
const byType = (items, type) => {
  if (!type) {
    return items
  }
  return items.flatMap(node => {
    const result = []
    for (const edge of node.edgesIn) {
      const parsed = parse(`${edge.name}@${edge.spec}`)
      if (choose(rules.edgeType, {
        registry: () => type === 'registry', listed: () => parsed.registry, equal: () => parsed.type === type,
      })) {
        result.push(edge.to)
      }
    }
    return result
  })
}

// Read one path at a time. In particular, a failed read or a matching
// iterator element must not evaluate another getter.
const comparisons = {
  truth: (value, expected) => !!value === expected,
  equal: (value, expected) => value === expected,
  above: (value, bound) => value > bound,
  some (values, key) {
    for (const item of values) {
      if (item[key]) {
        return true
      }
    }
    return false
  },
}
const field = (items, path, op, arg) => items.filter(item => {
  let value = item
  for (const key of path) {
    value = value[key]
  }
  return comparisons[op](value, arg)
})

const filters = {
  field,
  all: items => items,
  id: (items, id) => items.filter(n => choose(rules.id, {
    folder: () => id === n.name, declared: () => id === n.package.name,
  })),
  inherited: (items, type) => items.filter(n => n[type] || reachesType(n, type)),
  link: items => items.filter(n => choose(rules.link, {
    link: () => n.isLink, top: () => n.isTop, nested: () => !n.isRoot,
  })),
  type: byType,
  reject (items, code, message) { throw Object.assign(new Error(message), { code }) },
}

// Nested selectors can be the constructor for a missing result. Keep
// that result separate from graph Nodes and from other missing results.
class Pseudo {
  constructor ({ pkg } = {}) {
    if (pkg) {
      this.pkg = pkg
    }
    this.spaces = { before: '', after: '' }
    this.nodes = []
    this.type = 'pseudo'
  }
  get length () { return this.nodes.length }
  toString () {
    const contents = this.length ? '(' + this.nodes.join(',') + ')' : ''
    return this.spaces.before + (this.value ?? '') + contents + this.spaces.after
  }
}

const missing = ({ inventory, target }) => {
  const result = []
  for (const n of inventory) {
    for (const edge of n.edgesOut.values()) {
      if (edge.missing) {
        const pkg = { name: edge.name, version: edge.spec }
        const item = new target.constructor({ pkg })
        item.queryContext = { missing: true }
        item.edgesIn = new Set([edge])
        result.push(item)
      }
    }
  }
  return result
}

const evaluate = async (groups, initial, context) => {
  const { inventory, target, extensions } = context
  // :has changes scope to each candidate. :is and :not run on the
  // current items with the nested selector itself as the context.
  const nested = (groups, items, target) => evaluate(groups, items, { ...context, target })
  const functions = {
    ...filters, ...extensions(context),
    root: items => items.filter(n => n === target.root),
    scope: items => items.filter(n => n === target),
    missing: () => missing(context),
    async has (items, groups) {
      const result = []
      for (const item of items) {
        if ((await nested(groups, [item], item)).size) {
          result.push(item)
        }
      }
      return result
    },
    async is (items, groups) {
      return [...await nested(groups, items, new Pseudo())]
    },
    async not (items, groups) {
      const excluded = await nested(groups, items, new Pseudo())
      return items.filter(n => !excluded.has(n))
    },
  }
  const result = new Set()
  for (const [start, steps] of groups) {
    const inputs = { empty: [], inventory, initial }
    let current = inputs[start]
    for (const [source, relation, [name, ...args]] of steps) {
      inputs.current = current
      const selected = await functions[name](inputs[source], ...args)
      current = combine[relation](current, selected)
    }
    for (const node of current) {
      result.add(node)
    }
  }
  return result
}

module.exports = extensions => async function querySelectorAll (target, query, options) {
  const inventory = [...target.root.inventory.values()]
  if (!query) {
    return []
  }
  if (typeof query !== 'string') {
    throw new TypeError('str.replace is not a function')
  }
  const plan = call('arb.queryPlan', query)
  const result = await evaluate(plan, inventory, { target, inventory, options: options || {}, extensions })
  return [...result].sort((a, b) => compare(a.location, b.location))
}
