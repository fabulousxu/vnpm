'use strict'

// Observe the ordered identity set from the reference Diff.calculate
// on graphs with no physical children at the root. Filter dependencies
// and their extraneous children are still present in both inventories.
const assert = require('node:assert/strict')
const { call } = require('../../workspaces/arb-client.cjs')
const { run, old } = require('./arb-live.cjs')
const { scope } = require('../../workspaces/arb-diff-scope.cjs')
const Diff = old('@npmcli/arborist/lib/diff.js')
const reference = (a, b, f) => Diff.calculate({ actual: a, ideal: b, filterNodes: f }).filterSet

const trial = (mask, index) => (filter, effects) => {
  const instances = []
  const make = (id, loc, tree) => {
    const obj = { id, isRoot: !tree, location: loc, edgesOut: new Map(), children: new Map(),
      fsChildren: new Set(), inventory: new Map() }
    obj.root = tree || obj
    obj.target = obj
    obj.root.inventory.set(loc, obj)
    instances.push(obj)
    return obj
  }
  const a = make('old', '')
  const b = make('new', '')
  const left = make('left', 'shared', a)
  const right = make('right', 'shared', b)
  const oldDep = make('before', 'dep', a)
  const newDep = make('after', 'dep', b)
  const extra = make('extra', 'x', a)
  const link = make('link', 'alias', b)
  link.isLink = true
  link.target = right
  const add = (from, to, key) => {
    from.edgesOut.set(key, { get to () { effects.push([from.id, key]); return to } })
  }
  if (mask & 1) { add(a, left, 'l') }
  if (mask & 2) { add(b, link, 's') }
  if (mask & 4) { add(b, right, 'r') }
  if (mask & 8) { add(left, oldDep, 'd') }
  if (mask & 16) { add(right, newDep, 'n') }
  if (mask & 32) { add(newDep, link, 'loop') }
  if (mask & 64) { add(oldDep, left, 'loop') }
  if (mask & 128) {
    extra.extraneous = true
    left.children.set('x', extra)
    left.children.set('d', oldDep)
    add(extra, oldDep, 'ignored')
  }
  if (mask & 256) {
    add(newDep, a, 'root')
    add(right, null, 'missing')
    add(b, null, 'none')
    add(b, link, 'duplicate')
  }
  if (mask & 512) {
    b.inventory.delete('dep')
    a.inventory.delete('shared')
  }
  const filters = [[], [left], [right], [link], [oldDep, link], [right, left, right], [extra, b], [a, b],
    [right, { root: {} }], [null]]
  const result = filter(a, b, filters[index])
  return [result.constructor.name, [...result].map(item => [item.id, instances.indexOf(item)])]
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 1024; mask++) {
    for (let index = 0; index < 10; index++) {
      await compare(trial(mask, index))
    }
  }
  for (const value of [[], {}, 1, ['select'], false]) {
    const { state } = await protect(() => call('arb.diffScope', value))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-diff-scope', 'diff', scope, tests, reference)
  .catch(error => { console.error(error); process.exitCode = 1 })
