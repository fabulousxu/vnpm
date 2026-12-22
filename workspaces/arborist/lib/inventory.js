'use strict'

const debug = require('./debug.js')
const { callSync } = require('../../bridge.cjs')
const { primary, columns, actions, remove, foreign, unsupported } = callSync('arb.inventory', null)

const legacy = (node, names) => {
  for (const [prop, first] of names) {
    if (first ? Array.isArray(node.package[prop]) : node.package[prop]) {
      return first ? node.package[prop][0] : node.package[prop]
    }
  }
}

// Execute the selected read against the live object. The second lookup
// is observable when a getter has side effects.
const read = (node, key, order) => {
  for (const [op, data] of order) {
    if (op === 'package') {
      return node.package?.[key]
    }
    if (op === 'legacy' && node.package) {
      return legacy(node, data)
    }
    if ((op === 'own' && Object.hasOwn(node, key)) ||
        (op === 'defined' && node[key] !== undefined) ||
        (op === 'truthy' && node[key])) {
      return node[key]
    }
  }
}

module.exports = class Inventory extends Map {
  #tables = new Map(columns.map(([key]) => [key, new Map()]))

  constructor () {
    super()
  }

  get primaryKey () {
    return primary
  }

  get indexes () {
    return Array.from(this.#tables.keys())
  }

  * filter (fn) {
    for (const item of this.values()) {
      if (fn(item)) {
        yield item
      }
    }
  }

  add (node) {
    const root = super.get('')
    if (root && node.root !== root && node.root !== root.root) {
      debug(() => {
        throw Object.assign(new Error(foreign), {
          root: root.path,
          node: node.path,
          nodeRoot: node.root.path,
        })
      })
      return
    }
    const prior = super.get(node[primary])
    const action = actions[+!!prior][+(prior === node)]
    if (action === 'keep') {
      return
    }
    if (action === 'replace') {
      this.delete(prior)
    }
    super.set(node[primary], node)
    for (const [key, order, member] of columns) {
      const value = read(node, key, order)
      const index = member && value && typeof value === 'object' ? value[member] : value
      const table = this.#tables.get(key)
      if (!table.has(index)) {
        table.set(index, new Set())
      }
      table.get(index).add(node)
    }
  }

  delete (node) {
    if (!this.has(node)) {
      return
    }
    super.delete(node[primary])
    for (const [key, table] of this.#tables) {
      const bucket = table.get(read(node, key, remove))
      if (bucket) {
        bucket.delete(node)
        if (!bucket.size) {
          // Match the public API, even when the lookup came from package.
          table.delete(node[key])
        }
      }
    }
  }

  query (key, val) {
    const map = this.#tables.get(key)
    return arguments.length === 2 ? (map.has(val) ? map.get(val) : new Set()) : map.keys()
  }

  has (node) {
    return super.get(node[primary]) === node
  }

  set () {
    throw new Error(unsupported)
  }
}
