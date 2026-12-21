'use strict'
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const original = require(resolve(process.argv[2], 'workspaces/libnpmfund'))
const candidate = require('../../workspaces/libnpmfund/lib/tree.js')
const { observe } = require('./funding-observe.cjs')

const record = Object.freeze({ type: 'support', url: 'https://example.invalid/fund' })
const kinds = [record, 'https://another.invalid', '', [record, 'https://a.test'], undefined, null,
  [], 'not-a-url', [record, ['https://nested.test']], [false], { url: 'http://x' }, { type: 'no-url' }]
const names = ['a', 'b', 'x', 'a1', 'constructor', '__proto__', 'toString', 11, 1, undefined, '', 'a', 'f', '新']
const node = (name, version, funding, ...children) => ({
  name, package: { name, version, funding },
  edgesOut: new Map(children.map((to, i) => [i, { to }])), children: new Map(),
})
let count = 0
const compare = (tree, opts = {}) => {
  const left = structuredClone(opts)
  const right = structuredClone(opts)
  const a = observe(() => original.readTree(tree, left), left)
  const b = observe(() => candidate.readTree(tree, right), right)
  assert.deepStrictEqual(b, a, 'comparison ' + count + '\n' + JSON.stringify({ a, b }))
  count++
}

const deep = node('leaf', '1', record)
const sibling = node('leaf', '1', 'https://direct.test')
const a = node('a', '1', undefined, deep, node('another', '2', record))
const duplicate = node('a', '2', record, node('leaf', '2', record))
const r = node('root', '1', 'bad-url', a, sibling, duplicate)
const link = { target: a, isLink: true, children: new Map(), edgesOut: new Map() }
const diamond = node('diamond', '1', record, node('missing', '2', null, link, a), a, link, duplicate)
const cycle = node('cycle', '1', record)
cycle.edgesOut.set(1, { to: cycle })
cycle.edgesOut.set(2, { to: node('two', '1', [], cycle) })
const chain = node('one', '1', null, node('two', '1', null,
  node('three', '1', null, node('a', '1', record)), node('a', '9', record)))
const odd = node('keys', '1', null, ...names.map((n, i) => node(n, i, record)))
const missing = { edgesOut: new Map([[1, {}], [2, null], [3, { to: { name: 'no-pkg' } }]]) }
const collision = node('collision', 'v', null, node('a1', '2', null), node('a', '12', record))
for (const tree of [undefined, null, {}, {name: 'fallback'}, {path: '/p'}, {package:{}}, false,
  r, a, diamond, deep, cycle, chain, odd, collision, missing]) {
  for (const opts of [{}, null, { countOnly: true }, { countOnly: 'false' }]) {
    compare(tree, opts)
  }
}
const dep = candidate.readTree(r).dependencies
assert.equal(Object.getPrototypeOf(dep), null)
assert.equal(dep.leaf.funding.url, 'https://direct.test')
assert.equal(dep.another.funding, record)
const [key] = Object.getOwnPropertySymbols(dep)
assert.equal(key.description, 'trailingDependencies')
assert.equal(dep[key].another, dep.another)

const ws = node('workspace-root', '1', null, link, duplicate, node('z', 'v', record))
ws.realpath = '/local/project'
ws.inventory = new Map([['work/a', a], ['work/b', duplicate]])
ws.workspaces = new Map([['a', ws.realpath + '/work/a'], ['b', ws.realpath + '/work/b'],
  ['absent', ws.realpath + '/missing']])
a.children.set('z', ws.edgesOut.get(2).to)
ws.edgesOut.get(2).to.extraneous = true
for (const tree of [ws, r]) {
  for (const workspaces of [[], ['a'], ['b'], ['unknown'], ['absent'], ['a', 'b', 'unknown', 'absent']]) {
    for (const extra of [{}, { countOnly:true }, { registry:'https://fixture.test////' },
      { packumentCache:{} }, { lockfileVersion:'3' }, { global:true }, { registry:1 },
      { saveType:'bad' }, { path:2 }, { cache:true }, { lockfileVersion:2, saveType:'peer' }]) {
      compare(tree, { workspaces, ...extra })
    }
  }
}

// Link identity and link target are both in Arborist's workspace set.
// A target on a non-link does not change the workspace's outgoing path.
const transitive = node('link-extra', '1', record)
const hidden = node('other', '2', record)
const selected = node('w', '3', null, link, { ...node('proxy', '1', null), target: hidden })
link.children.set('transitive', transitive)
transitive.extraneous = true
const graph = node('root', '1', null, selected, transitive, hidden)
graph.realpath = '/local/project'
graph.inventory = new Map([['w', selected]])
graph.workspaces = new Map([['w', graph.realpath + '/w']])
for (const countOnly of [true, false]) {
  compare(graph, { countOnly, workspaces: ['w'] })
}

let state = 674905
const random = bound => {
  state = (Math.imul(1664525, state) + 1013904223) >>> 0
  return (state >>> 4) % bound
}
const pick = items => items[random(items.length)]
for (let i = 0; i < 240; i++) {
  const nodes = Array.from({ length: 2 + random(34) }, () =>
    node(pick(names), pick(['1', '12', '2', undefined, 0, 2, false]), pick(kinds)))
  for (const n of nodes) {
    for (let j = 0, end = random(6); j < end; j++) {
      const target = pick(nodes)
      const to = random(2) ? target : { target }
      n.edgesOut.set(j, { to })
    }
  }
  compare(nodes[0])
  compare(nodes[0], { countOnly: true })
}
process.stdout.write(JSON.stringify(count))
