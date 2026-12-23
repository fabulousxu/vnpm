'use strict'

// test/diff.js filtered diff, workspace pruning, removal and version checks.
const assert = require('node:assert/strict')
const { call } = require('../../workspaces/arb-client.cjs')
const { run, old } = require('./arb-live.cjs')
const Diff = require('../../workspaces/arborist/lib/diff.js')
const Node = old('@npmcli/arborist/lib/node.js')
const Link = old('@npmcli/arborist/lib/link.js')
const ids = nodes => [...nodes].map(n => n?.id)
const report = (d, parent, root, omit) => [
  d.action, d.actual?.id, d.ideal?.id, d.resolved, d.integrity, Object.keys(d), d.parent === parent,
  d.filterSet === root.filterSet, d.omit === omit, ids(d.unchanged), ids(d.removed),
  d.leaves.map(l => [l.actual?.id, l.ideal?.id, l === d, l.parent?.actual?.id, l.parent?.ideal?.id]),
  d.children.map(c => report(c, d, root, omit)),
]

const trial = (mask, select) => (Ctor, effects) => {
  const nodes = []
  const omit = new Set(mask & 1 ? ['dev'] : [])
  const make = (id, path, top, version = 1) => {
    let parent
    const node = {
      id, path, location: path, isRoot: !top, version, package: {}, binPaths: [],
      children: new Map(), edgesOut: new Map(), fsChildren: new Set(), inventory: new Map(),
      get parent () { return parent },
      set parent (p) {
        effects.push(['reparent', id, p.id])
        parent?.children.delete(id)
        parent = p
        parent.children.set(id, node)
      },
    }
    node.root = top || node
    node.target = node
    node.root.inventory.set(path, node)
    nodes.push(node)
    return node
  }
  const attach = (parent, id, path, version) => {
    const child = make(id, path, parent.root, version)
    child.parent = parent
    parent.edgesOut.set(id, { to: child })
    return child
  }
  const a = make('a', '')
  const b = make('b', '')
  const x = attach(a, 'ax', 'x')
  const y = attach(b, 'bx', 'x', mask & 2 ? 2 : 1)
  const u = attach(x, 'au', 'x/u')
  const v = attach(y, 'bv', 'x/u', mask & 4 ? 1 : 2)
  const old = attach(x, 'old', 'x/old')
  const fresh = attach(y, 'new', 'x/new')
  attach(u, 'auo', 'x/u/o')
  attach(v, 'bvn', 'x/u/n')
  attach(a, 'gone', 'gone')
  attach(b, 'add', 'add')
  if (mask & 8) {
    y.package.bundleDependencies = ['old']
    old.inBundle = true
    old.inDepBundle = true
  }
  if (mask & 16) {
    old.extraneous = true
    x.edgesOut.delete('old')
  }
  if (mask & 32) {
    fresh.shouldOmit = set => { effects.push(['omit', set === omit]); return set.has('dev') }
    v.inert = true
  }
  if (mask & 64) {
    y.shouldOmit = set => set.has('dev')
    fresh.inDepBundle = true
  }
  if (mask & 128) {
    const fs = make('ws', 'lib', b)
    b.fsChildren.add(fs)
    attach(fs, 'f-child', 'lib/ws')
    attach(fs, 'f-replace', 'add', 4)
  }
  if (mask & 256) {
    const wrapper = make('wrapper', 'root-target', b)
    b.isLink = true
    b.target = wrapper
    wrapper.children = b.children
    wrapper.fsChildren = b.fsChildren
    wrapper.edgesOut = b.edgesOut
  }
  if (mask & 512) {
    x.edgesOut.set('absent', {})
    v.edgesOut.set('back', { to: y })
    y.patchRemoved = true
  }
  if (mask & 1024) {
    a.edgesOut.set('cycle', { to: u })
    v.patched = { integrity: 'test' }
    y.package.bundleDependencies = []
  }
  const filterNodes = [[], [x], [y], [v, fresh], [old, y], [b], [a, b], [u, y, u]][select]
  const d = Ctor.calculate({ actual: a, ideal: b, filterNodes, omit })
  const fields = nodes.map(n => [n.id, n.inert, n.parent?.id, ids(n.children.values())])
  return [report(d, null, d, omit), ids(d.filterSet), fields]
}

const linked = (mask, filter) => Ctor => {
  const make = (id, next) => {
    const root = new Node({ path: '/tree', pkg: { name: 'root', dependencies: { a: '*', w: '*' } } })
    const version = next && (mask & 1) ? '2.0.0' : '1.0.0'
    const a = new Node({ parent: root, name: 'a', pkg: { name: 'a', version } })
    const w = new Node({ root, path: '/tree/pkg/w', pkg: { name: 'w', version } })
    const link = new Link({ target: w, parent: root, name: 'w' })
    if (!next || (mask & 2)) {
      new Node({ parent: w, name: 'nested', pkg: { name: 'nested', version } })
    }
    if (next && (mask & 4)) {
      link.inert = true
    }
    if (mask & 8) {
      new Node({ parent: a, name: 'child', pkg: { name: 'child', version } })
    }
    if (next && (mask & 16)) {
      a.patchRemoved = true
    }
    for (const n of root.inventory.values()) {
      n.id = id + n.location
    }
    return { root, a, link, w }
  }
  const left = make('a:', false)
  const right = make('b:', true)
  const omit = new Set()
  const filterNodes = [[], [left.w], [right.link], [right.w, left.a]][filter]
  const d = Ctor.calculate({ actual: left.root, ideal: right.root, omit, filterNodes })
  return [report(d, null, d, omit), ids(d.filterSet)]
}

const tests = async (compare, protect) => {
  await compare(Ctor => [Ctor.name, Ctor.length, Ctor.calculate.length, Object.getOwnPropertyNames(Ctor)])
  for (let mask = 0; mask < 2048; mask++) {
    for (let i = 0; i < 8; i++) {
      await compare(trial(mask, i))
    }
  }
  for (let i = 0; i < 32; i++) {
    for (let j = 0; j < 4; j++) {
      await compare(linked(i, j))
    }
  }
  for (const args of [null, undefined, 1, {}, { filterNodes: [null] }, { actual: {}, ideal: {} },
    { actual: { isRoot: true }, ideal: { isRoot: true } }]) {
    await compare(Ctor => new Ctor(args))
    await compare(Ctor => {
      const d = Ctor.calculate(args)
      return [d.action, d.children, d.leaves[0] === d]
    })
  }
  for (const args of [[], {}, 1, [[], [-1]], [[4294967296], []], [[1.1], []], [[], [null]]]) {
    const { state } = await protect(() => call('arb.diffTree', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-diff-tree', 'diff', Diff, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
