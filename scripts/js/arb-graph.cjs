'use strict'

// Observable fixtures for Arborist's graph utilities. A node or edge
// reference is checked by identity, never by its name or serialized data.
const assert = require('node:assert/strict')

const bits = (n, mask) => Array.from({ length: n }, (_, i) => i).filter(i => mask & (1 << i))
const edges = (n, mask) => bits(n * n, mask).map(i => [Math.floor(i / n), i % n])

const graph = (count, arcs, effects, { inert = 0, top = 0, fail = -1, observe = false } = {}) => {
  const event = (...args) => {
    effects.push(args)
    if (effects.length === fail) {
      throw Object.assign(new Error('read failed'), { args })
    }
  }
  const field = (object, name, value, key) => {
    Object.defineProperty(object, name, { configurable: true, get: () => {
      if (observe) {
        event(name, key)
      }
      return value
    } })
  }
  const outgoing = Array.from({ length: count }, () => new Map())
  const incoming = Array.from({ length: count }, () => new Set())
  const nodes = outgoing.map((out, i) => {
    const node = { name: 'same' }
    field(node, 'edgesOut', out, i)
    field(node, 'edgesIn', incoming[i], i)
    field(node, 'inert', !!(inert & (1 << i)), i)
    field(node, 'isTop', !!(top & (1 << i)), i)
    return node
  })
  const table = arcs.map(([from, to, opts = {}], i) => {
    const edge = { name: 'same', index: i }
    field(edge, 'from', nodes[from], i)
    field(edge, 'to', nodes[to] ?? null, i)
    field(edge, 'valid', opts.valid ?? true, i)
    field(edge, 'peer', !!opts.peer, i)
    field(edge, 'optional', !!opts.optional, i)
    outgoing[from]?.set(i, edge)
    incoming[to]?.add(edge)
    return edge
  })
  const identify = set => {
    assert.equal(Object.getPrototypeOf(set), Set.prototype)
    return [...set].map(n => {
      const index = nodes.indexOf(n)
      assert(index >= 0)
      return index
    })
  }
  return { nodes, outgoing, incoming, table, identify, event }
}

module.exports = { bits, edges, graph }
