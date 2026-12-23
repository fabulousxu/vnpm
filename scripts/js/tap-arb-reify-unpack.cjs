'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const { walk, selected } = require('../vnpm-adapter/workspaces/arb-reify-unpack.cjs')
const reify = Symbol.for('reifyNode')
const unpack = Symbol.for('unpackNewModules')
const make = (name, action = 'ADD') => ({ action, ideal: { name }, children: [] })

t.test('descent by diff identity, cycle, sparse children, repeated node', async t => {
  const arb = new Arborist({ offline: true })
  const root = make('root', null)
  const a = make('a', 'CHANGE')
  const b = make('b')
  const c = make('c', 'REMOVE')
  const missing = make('missing')
  const extra = make('extra')
  missing.ideal = null
  extra.ideal = b.ideal
  extra.children = undefined
  root.children = [a, , b, c, missing]
  c.children.push(a, root)
  a.children.push(extra)
  const events = []
  const time = (event, name) => events.push([event, name])
  process.on('time', time)
  try {
    arb.diff = root
    arb[reify] = node => {
      events.push(node.name)
      return Promise.resolve(node)
    }
    t.equal(await arb[unpack](), true)
    t.same(events, [['start', 'reify:unpack'], 'a', 'b', 'b', ['end', 'reify:unpack']])
  } finally {
    process.off('time', time)
  }
  let deep = make('leaf')
  for (let i = 0; i < 15000; ++i) {
    deep = { children: [deep] }
  }
  let total = 0
  walk(deep, () => total++)
  t.equal(total, 15001)
})

t.test('a missing bundled node needs delivery unless already unpacked or root', t => {
  const state = { bundleMissing: new Set(), bundleUnpacked: new Set() }
  const diff = make('dep')
  const node = diff.ideal
  let reads = 0
  Object.defineProperty(node, 'inDepBundle', { get () { reads++; return true } })
  t.equal(selected(diff, state), undefined)
  state.bundleMissing.add(node)
  t.equal(selected(diff, state), node)
  state.bundleUnpacked.add(node)
  t.equal(selected(diff, state), undefined)
  state.bundleUnpacked.clear()
  node.isRoot = true
  t.equal(selected(diff, state), undefined)
  t.equal(reads, 1)
  t.end()
})

t.test('late rejection uses the first input after all started jobs finish', async t => {
  const arb = new Arborist({ offline: true })
  arb.diff = make('first')
  arb.diff.children.push(make('second'))
  const first = new Error('first')
  const second = new Error('second')
  let reject
  const started = []
  arb[reify] = node => {
    started.push(node.name)
    return node.name === 'first'
      ? new Promise((_, fail) => { reject = fail })
      : Promise.reject(second)
  }
  const pending = arb[unpack]()
  t.same(started, ['first', 'second'])
  await new Promise(resolve => setImmediate(resolve))
  reject(first)
  t.equal(await pending.catch(e => e), first)
})
