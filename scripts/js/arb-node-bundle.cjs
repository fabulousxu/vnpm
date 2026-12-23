'use strict'

// test/node.js, bundled dependencies logic, and getBundler preserves
// explicit array traversal state. Receivers use their own implementation's
// private parent slot so no constructor can precompute an answer.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arb-node-bundle.cjs')
const slot = require('../../workspaces/arb-node-slots.cjs')
const Node = old('@npmcli/arborist/lib/node.js')
const reference = new Node({ path: '/project', pkg: { name: 'root' } })
const parentKey = Object.getOwnPropertySymbols(reference).find(s => s.description === '_parent')
assert.equal(typeof parentKey, 'symbol')

const graph = (flags, edges, mode, index) => (C, effects) => {
  const key = C === Native ? slot.parent : parentKey
  const nodes = []
  for (const [i, parent] of [-1, 0, 0, 1, 1, 3].entries()) {
    const node = Object.create(C.prototype)
    const owned = [1, 2, 3, 4, 5].filter(id => flags & (1 << id)).map(id => 'n' + id)
    const pkg = !i || !(flags & 1) ? { bundleDependencies: owned } : undefined
    Object.defineProperties(node, {
      name: { value: 'n' + i }, edgesIn: { value: new Set() }, root: { value: nodes[0] || node },
      [key]: { get () { effects.push(['parent', i]); return nodes[parent] || null } },
      package: { get () { effects.push(['package', i]); return pkg } },
    })
    nodes.push(node)
  }
  const arcs = [[1, 2], [2, 1], [3, 4], [4, 3], [5, 2], [0, 2], [4, 4], [2, 3]]
  for (const [k, [from, to]] of arcs.entries()) {
    if (edges & (1 << k)) {
      nodes[to].edgesIn.add({ get from () { effects.push(['from', from, to]); return nodes[from] } })
    }
  }
  const ref = value => nodes.indexOf(value)
  const node = nodes[index]
  const seen = mode === 0 ? [] : mode === 1 ? new Set() : [nodes[1], nodes[1]]
  const result = node.getBundler(seen)
  const trace = [...seen].map(ref)
  const again = node.getBundler(seen)
  return [ref(result), result === null, trace, [...seen].map(ref), again === null, node.inBundle, node.inDepBundle]
}
const tests = async (compare, protect) => {
  for (let flags = 0; flags < 64; flags++) {
    for (const edges of [0, 1, 2, 3, 4, 8, 12, 16, 33, 112, 128, 255]) {
      for (const mode of [0, 1, 2]) {
        for (let i = 0; i < 6; i++) {
          await compare(graph(flags, edges, mode, i))
        }
      }
    }
  }
  for (const data of [{}, 0, 'a', [], [true]]) {
    const { state } = await protect(() => call('arb.nodeBundle', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-bundle', 'node', Native, tests, Node)
  .catch(error => { console.error(error); process.exitCode = 1 })
