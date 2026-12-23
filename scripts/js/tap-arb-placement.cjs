'use strict'

process.env.ARBORIST_DEBUG = '1'
const t = require('tap')
const Placement = require('../vnpm-adapter/workspaces/arborist/lib/can-place-dep.js')

const target = () => ({
  root: { inventory: new Map([['z', { version: '2' }], ['a', { version: '1' }]]) },
  edgesOut: new Map(),
  children: new Map(),
  isProjectRoot: true,
  * ancestry () { yield this },
})
const dep = name => ({ name, errors: [], edgesOut: new Map(), satisfies: () => true })

t.test('snapshots and peer paths preserve graph identity', t => {
  const from = target()
  const edge = { name: 'x', from }
  const node = dep('x')
  t.throws(() => new Placement({ dep: {
    ...node,
    satisfies: () => from.root.inventory.delete('a'),
  }, edge, target: from }), {
    message: 'tree changed in CanPlaceDep',
    expect: '[["a",null,"1",null],["z",null,"2",null]]',
    actual: '[["z",null,"2",null]]',
  })
  const y = dep('y')
  const next = { from, name: 'y', peer: true, to: y }
  node.edgesOut.set('y', next)
  y.edgesOut.set('cycle', { peer: true, to: node })
  node.edgesOut.set('again', next)
  t.throws(() => new Placement({ dep: node, edge, target: from }), {
    message: 'checking same dep repeatedly',
  })
  node.edgesOut.delete('again')
  const trial = new Placement({ dep: node, edge, target: from })
  t.equal(trial.canPlace, Placement.OK)
  t.equal(trial.canPlacePeers(Placement.REPLACE), Placement.OK)
  t.equal(trial.canPlaceSelf, Placement.REPLACE)
  t.equal(trial.children.length, 1)
  t.equal(trial.children[0].top, trial)
  t.equal(trial.children[0].deepestNestingTarget, from)
  trial.canPlace = null
  t.equal(trial.description, null)
  trial.canPlace = 'legacy'
  t.equal(trial.description, 'legacy')
  t.end()
})

t.test('truthy invalid version reaches the semver error before replacement', t => {
  const trial = {
    dep: { version: 7, matches: () => false },
    current: { version: '1.0.0' },
  }
  t.throws(() => Placement.prototype.checkCanPlaceCurrent.call(trial), {
    name: 'TypeError', message: 'Invalid version. Must be a string. Got type "number".',
  })
  t.end()
})
