'use strict'

// test/node.js, overrides, addEdgeIn/deleteEdgeIn and reloading named edges.
// Override sets are shared input objects, not the implementations under test.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arb-node-overrides.cjs')
const Override = old('@npmcli/arborist/lib/override-set.js')
const slots = [undefined, null]
for (const version of ['1', '2']) {
  const root = new Override({ overrides: { x: { '.': version, z: '^3' }, y: '1' } })
  slots.push(root, root.children.get('x'), root.children.get('x').children.get('z'), root.children.get('y'))
}
const ref = obj => slots.indexOf(obj)
const instance = (C, fields = {}) => Object.create(C.prototype, Object.fromEntries(Object.entries({
  name: 'x', version: '1', location: 'p', edgesOut: new Map(), edgesIn: new Set(),
  children: new Map(), fsChildren: new Set(), root: {}, isProjectRoot: true, ...fields,
}).map(([k, value]) => [k, { value, writable: true, configurable: true, enumerable: true }])))
const scenario = (current, first, second, mode) => (C, effects) => {
  const n = instance(C, { overrides: current })
  const snap = () => [ref(n.overrides), [...n.edgesIn].map(edge => ref(edge.overrides)), n.overridden]
  const incoming = [first, second].map(overrides => ({ overrides, from: { overrides: current } }))
  const to = { updateOverridesEdgeInAdded: next => effects.push(['propagate', ref(next)]) }
  if (mode & 1) {
    n.root.meta = { addEdge: edge => effects.push(['add', incoming.indexOf(edge), snap()]) }
  }
  const out = { name: 'x', rawSpec: '1', type: 'prod', spec: '1',
    reload: hard => effects.push(['reload', hard, snap()]), to: mode & 2 ? to : null }
  n.addEdgeOut(out)
  effects.push(['out', ref(out.overrides)])
  const values = []
  for (const edge of incoming) {
    n.addEdgeIn(edge)
    values.push(snap())
    values.push(n.updateOverridesEdgeInAdded(edge.overrides))
  }
  for (const edge of (mode & 1 ? incoming.reverse() : incoming)) {
    values.push(n.updateOverridesEdgeInRemoved(edge.overrides))
    n.deleteEdgeIn(edge)
    values.push(snap())
  }
  return values
}

const propagation = (mask, start, supplied) => (C, effects) => {
  const reload = Object.getOwnPropertySymbols(C.prototype).find(sym => sym.description === '_reloadNamedEdges')
  assert.equal(typeof reload, 'symbol')
  const make = (id, shift) => {
    const node = instance(C, { location: id })
    const target = { location: (mask & (2 << shift)) ? start + '/node_modules/x' : 'other' }
    if (mask & (1 << shift)) {
      node.edgesOut.set('x', { name: 'x', to: mask & (8 << shift) ? target : null,
        reload: hard => effects.push([id, 'reload', hard]) })
    }
    node.resolve = name => {
      effects.push([id, 'resolve', name])
      return mask & (4 << shift) ? target : null
    }
    return node
  }
  const root = make('top', 0)
  root.children.set('child', make('child', 4))
  root.fsChildren.add(make('other', 8))
  root[reload]('x', supplied ? start : undefined)
  return effects.length
}
const tests = async (compare, protect) => {
  for (const current of slots) {
    for (const a of slots) {
      for (const b of slots) {
        for (const mode of [0, 1, 2, 3]) {
          await compare(scenario(current, a, b, mode))
        }
      }
    }
  }
  for (const spec of ['a', '1', '^2', '$ref', '', null]) {
    for (const rawSpec of ['1', '^2', '$ref']) {
      for (const enabled of [true, false]) {
        for (const root of [true, false]) {
          await compare(C => {
            const n = instance(C, { isProjectRoot: root, overrides: enabled ? slots[2] : null })
            n.edgesOut.set('a', { name: '@s/a', spec, rawSpec })
            return n.assertRootOverrides()
          })
        }
      }
    }
  }
  for (let index = 0; index < 4096; index++) {
    await compare(propagation(index, index % 2 ? 'top' : '', index % 3 === 0))
  }
  for (const data of [false, [], ['location', 2, 'x'], ['conflict'], ['other', '', '']]) {
    const { state } = await protect(() => call('arb.nodeOverrides', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-overrides', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
