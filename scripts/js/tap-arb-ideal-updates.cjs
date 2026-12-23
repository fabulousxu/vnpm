'use strict'

const t = require('tap')
const { join } = require('node:path')
const { queue, globals } = require('../vnpm-adapter/workspaces/arb-ideal-updates.cjs')
const named = Symbol.for('updateNames')
const all = Symbol.for('updateAll')

t.test('only nested non-bundled dependents are queued in inventory order', t => {
  const log = []
  const d = i => ({ from: { name: 'source', location: String(i) } })
  const edgesIn = [d(3), d(2), d(1)]
  const inventory = [{ name: 'n', edgesIn }, { name: 'n', inDepBundle: true },
    { name: 'n', isTop: true }, { name: 'x' }]
  const arb = {
    options: {}, [named]: ['n'], idealTree: { inventory },
    addTracker (...args) { log.push(args) },
  }
  const state = { depsQueue: [] }
  t.equal(queue(arb, state), false)
  t.strictSame(log, ['3', '2', '1'].map(id => ['idealTree', 'source', id]))
  for (const [i, edge] of edgesIn.entries()) {
    t.equal(state.depsQueue[i], edge.from)
  }
  arb.options.global = true
  t.equal(queue(arb, state), true)
  arb[named] = []
  t.equal(queue(arb, state), false)
  arb[all] = true
  t.equal(queue(arb, state), true)
  t.equal(log.length, 3)
  t.end()
})

t.test('global updates distinguish installed, retired, and linked entries', async t => {
  const path = t.testdir({
    local: {},
    node_modules: {
      '@s': { x: t.fixture('symlink', '../../local'), '.x': {} },
      p: {}, '.q': {}, 'not\\here': {},
    },
    bad: { node_modules: { '@not-a-scope': 'no', a: {} } },
  })
  const arb = { path, [named]: ['@s/x', 'p', '.q'] }
  const tree = { package: { dependencies: {} } }
  t.strictSame(await globals(arb, tree), ['@s/x', 'p'])
  t.strictSame(tree.package.dependencies, { '@s/x': 'file:' + join(path, 'local'), p: '*' })
  arb[all] = true
  arb[named] = []
  t.strictSame(await globals(arb, tree), [])
  t.strictSame(tree.package.dependencies, { '@s/x': 'file:' + join(path, 'local'), p: '*', 'not/here': '*' })
  arb.path = join(path, 'bad')
  tree.package.dependencies = {}
  t.strictSame(await globals(arb, tree), [])
  t.strictSame(tree.package.dependencies, {})
})
