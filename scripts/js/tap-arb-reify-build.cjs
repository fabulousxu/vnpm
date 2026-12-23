'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const build = Symbol.for('build')
const make = (name, action = 'ADD') => ({ action, ideal: { name }, children: [] })

t.test('post-order by diff identity, cycle, project roots and unchanged links', async t => {
  const arb = new Arborist({ offline: true })
  const root = make('project', null)
  root.ideal.isProjectRoot = true
  const a = make('a', 'CHANGE')
  const b = make('b')
  const c = make('c', 'REMOVE')
  const other = make('other')
  other.ideal = b.ideal
  other.children = undefined
  root.children.push(a, c, b)
  a.children.push(root, b, other)
  c.children.push(make('skipped'))
  const target = {}
  const link = { root: { target }, parent: target, isLink: true }
  const top = { ...link, inert: true, target: { fsTop: target } }
  const ignored = { ...top, parent: null, target: {} }
  root.unchanged = [link, top, ignored, { ...link, isLink: false }, link]
  arb.diff = root
  const events = []
  const timer = (event, name) => events.push([event, name])
  process.on('time', timer)
  try {
    arb.rebuild = async options => {
      const expected = [b.ideal, b.ideal, a.ideal, link, top, link]
      t.same(options, { nodes: expected, handleOptionalFailure: true })
      options.nodes.forEach((item, i) => t.equal(item, expected[i]))
      events.push('rebuild')
    }
    t.equal(await arb[build](), true)
    t.same(events, [['start', 'reify:build'], 'rebuild', ['end', 'reify:build']])
  } finally {
    process.off('time', timer)
  }
})

t.test('deep chain and rejection from rebuild', async t => {
  const arb = new Arborist({ offline: true })
  let diff = make(0)
  for (let i = 1; i <= 15000; ++i) {
    diff = { ...make(i), children: [diff] }
  }
  diff.unchanged = []
  arb.diff = diff
  const failure = new Error('install failed')
  arb.rebuild = async ({ nodes }) => {
    t.equal(nodes.length, 15001)
    t.ok(nodes.every((node, i) => node.name === i))
    throw failure
  }
  t.equal(await arb[build]().catch(er => er), failure)
})
