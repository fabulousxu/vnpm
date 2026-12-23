'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const limit = require('../vnpm-adapter/workspaces/arb-ideal-tasks.cjs')
const load = Symbol.for('loadBundlesAndUpdateTrees')
const reify = Symbol.for('reifyNode')
const diff = Symbol.for('diffTrees')
const payload = Symbol.for('bundledPayloadPaths')
const trash = Symbol.for('trashList')
const unpack = Symbol.for('unpackNewModules')

t.test('empty and displaced owners, then report a missing bundle member', async t => {
  const root = {}
  const events = []
  class Demo extends Arborist {
    async loadActual ({ root: item, transplantFilter }) {
      events.push(['read', item.name])
      for (const node of item.children.values()) {
        events.push([node.name, transplantFilter(node)])
      }
    }
  }
  const arb = new Demo({ path: t.testdir({}), offline: true })
  arb.idealTree = root
  const item = (name, depth, fields = {}) => ({
    name, root, depth, path: arb.path + '/node_modules/' + name, children: new Map(),
    package: { bundleDependencies: ['b'] }, parent: { resolve: () => null }, ...fields,
  })
  const wrap = ideal => ({ ideal, action: 'ADD', children: [] })
  arb.diff = { ideal: null, children: [wrap(item('no', 1, { package: {} })),
    wrap(item('root', 0, { isProjectRoot: true })), wrap(item('empty', 1, { package: { bundleDependencies: [] } }))] }
  t.equal(arb[load](), undefined)
  const a = item('a', 1)
  const b = item('b', 2, { inDepBundle: true, package: { _id: 'b@1' } })
  const c = item('c', 2, { inDepBundle: true, package: {} })
  const d = item('d', 3)
  const old = item('old', 1)
  a.children.set('b', b).set('c', c)
  arb[trash].add(old.path)
  arb.diff.children = [a, b, c, d, old, item('link', 1, { target: root })].map(wrap)
  arb[diff] = () => events.push('diff')
  arb[reify] = async node => {
    events.push(['unpack', node.name])
    d.root = null
    return node
  }
  await arb[load]()
  t.same(events, [['unpack', 'a'], ['read', 'a'], ['b', true], ['c', false], 'diff'])
  t.same([...arb[payload]], [b.path])
  arb.diff.children = [a, b, c].map(wrap)
  await arb[unpack]()
  t.same(events.slice(5), [['unpack', 'c']])
})

t.test('outside users keep a cycle, unused candidates detach', async t => {
  const arb = new Arborist({ path: t.testdir({}), offline: true })
  const root = arb.idealTree = {}
  const node = name => ({
    name, root, edgesIn: new Set(), edgesOut: new Map(), path: arb.path + '/node_modules/' + name,
    binPaths: [],
  })
  const edge = (from, to) => {
    const link = { from, to }
    from.edgesOut.set(to, link)
    to?.edgesIn.add(link)
  }
  const x = node('x')
  const y = node('y')
  const z = node('z')
  edge(x, y)
  edge(y, x)
  edge(node('outside'), y)
  edge(z, null)
  const children = new Map([['x', x], ['z', z]])
  const owners = [{ children, parent: { resolve: name => children.get(name) } }]
  let diffs = 0
  arb[diff] = () => diffs++
  const byDepth = new Map([[1, owners], ['maxBundleDepth', 1]])
  t.equal(arb[load](2, byDepth), undefined)
  t.equal(diffs, 1)
  t.equal(x.root, root)
  t.equal(y.root, root)
  t.equal(x.extraneous, false)
  t.equal(y.extraneous, false)
  t.equal(z.root, null)
  t.equal(z.extraneous, true)
  t.same([...arb[trash]], [z.path])
})

t.test('late rejection is still the first rejection, even when falsy', async t => {
  let done = false
  let close
  const held = new Promise(resolve => { close = resolve })
  const result = limit([() => held, () => Promise.reject(false), () => Promise.reject(2)], 3, true)
    .catch(error => { done = true; return error })
  await new Promise(resolve => setImmediate(resolve))
  t.notOk(done)
  close()
  t.equal(await result, false)
  t.ok(done)
})
