'use strict'

// test/node.js: load deps, replacing package and changing workspaces.
// Observe old, detached references as well as the final map and its order.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arb-node-deps.cjs')(() => {})
const Names = old('@npmcli/arborist/lib/case-insensitive-map.js')
const tracked = (obj, key, getter) => Object.defineProperty(obj, key, { get: getter, configurable: true })
const scenario = (mask, ws, change) => (C, effects) => {
  const n = new C({ path: '/p', pkg: {} })
  const edgesOut = new Names()
  const all = []
  const snapshot = () => [[...edgesOut].map(([key, e]) =>
    [key, all.indexOf(e), e.name, e.rawSpec, e.type, e.accept, e.error, e.from === n]),
    all.map(e => [e.from === n, e.to, e.error])]
  const source = mask & 16 ? {} : null
  if (source) {
    for (const [i, k] of ['globalTop', 'isTop', 'path'].entries()) {
      tracked(source, k, () => {
        effects.push('src.' + k)
        return mask & (32 << i)
      })
    }
  }
  for (const [k, v] of Object.entries({
    edgesOut, edgesIn: new Set([1, 2].map(i => ({ reload: hard => effects.push(['in', i, hard, snapshot()]) }))),
    resolve (name) { effects.push(['resolve', name]); return null },
    addEdgeOut (edge) {
      all.push(edge)
      edgesOut.set(edge.name, edge)
      effects.push(['add', edge.name, edge.type, edge.rawSpec, edge.accept])
    },
  })) {
    Object.defineProperty(n, k, { value: v, configurable: true })
  }
  for (const [k, v] of Object.entries({ path: mask & 1 ? '/p' : '', globalTop: mask & 2, isTop: mask & 4,
    isInStore: mask & 8, sourceReference: source, legacyPeerDeps: mask & 256 })) {
    tracked(n, k, () => { effects.push(k); return v })
  }
  const pkg = new Proxy({
    peerDependencies: { a: '1', b: '2', c: '1', d: '3' },
    peerDependenciesMeta: { a: { optional: true }, b: null, d: { optional: 'yes' } },
    acceptDependencies: { c: '', b: '4', w: '2' }, dependencies: { c: '2', A: '4', x: '1' },
    optionalDependencies: { x: '3', w: '*' }, devDependencies: { d: '5', z: '3' },
  }, { get (obj, k) { effects.push('pkg.' + String(k)); return obj[k] } })
  const start = n.workspaces
  n.package = pkg
  const initial = snapshot()
  const a = ws & 1 ? new Map([['a', './a'], ['w', '../ws']]) : ws & 2 ? new Map() : undefined
  n.workspaces = a
  const first = [snapshot(), n.workspaces === a]
  try {
    if (change) {
      n.workspaces = change === 1 ? new Map([['w', './w'], ['b', '../b']]) : null
    }
    n.package = ws & 2 ? { peerDependencies: ['1'], dependencies: { w: '4', x: '4' } } : pkg
    return [start, initial, first, snapshot(), n.package === pkg, n.workspaces === a]
  } finally {
    effects.push(['end', snapshot()])
  }
}
const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    for (let ws = 0; ws < 4; ws++) {
      for (let change = 0; change < 3; change++) {
        await compare(scenario(mask, ws, change))
      }
    }
  }
  for (const pkg of [false, null, undefined, 23, 'abc', [], { dependencies: 'ab' },
    { peerDependencies: 'x' }, { dependencies: { a: '1', b: 2 } },
    { peerDependencies: { a: null } }, { acceptDependencies: { x: null }, dependencies: { x: '1' } }]) {
    await compare((C, effects) => {
      const n = new C({ path: '/p', pkg: {} })
      for (const [key, value] of Object.entries({ edgesOut: new Map(), edgesIn: new Set(),
        resolve: () => null, addEdgeOut (edge) { this.edgesOut.set(edge.name, edge) } })) {
        Object.defineProperty(n, key, { value })
      }
      try {
        n.package = pkg
        return n.package
      } finally {
        effects.push([...n.edgesOut].map(([k, e]) => [k, e.type, e.rawSpec]))
      }
    })
  }
  for (const data of [false, '', {}, [], ['invalid']]) {
    const { state } = await protect(() => call('arb.nodeDeps', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-node-deps', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
