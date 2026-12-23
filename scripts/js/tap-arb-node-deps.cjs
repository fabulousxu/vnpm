'use strict'

const t = require('tap')
const make = require('../vnpm-adapter/workspaces/arb-node-deps.cjs')
const init = (debug = fn => fn()) => {
  const C = make(debug)
  return Object.assign(new C(), { edgesIn: new Set(), edgesOut: new Map(),
    isTop: true, path: '/p', resolve: () => null, addEdgeOut (edge) { this.edgesOut.set(edge.name, edge) } })
}
t.test('changing package and workspace membership', t => {
  const n = init()
  t.equal(n.workspaces, null)
  const reloads = []
  n.edgesIn.add({ reload: hard => reloads.push(hard) })
  n.package = { peerDependencies: { a: '1', b: '2' }, acceptDependencies: { b: '' },
    peerDependenciesMeta: { a: { optional: true } }, dependencies: { c: '3' },
    optionalDependencies: { d: '1' }, devDependencies: { d: '4' } }
  const entries = () => [...n.edgesOut].map(([k, v]) => [k, v.type, v.rawSpec])
  t.strictSame(entries(), [['b', 'peer', '2'], ['a', 'peerOptional', '1'], ['c', 'prod', '3'], ['d', 'dev', '4']])
  t.equal(n.edgesOut.get('b').accept, '*')
  const prev = n.edgesOut.get('a')
  const one = new Map([['a', './a'], ['c', './c']])
  n.workspaces = one
  t.equal(n.workspaces, one)
  t.equal(prev.error, 'DETACHED')
  t.strictSame(entries(), [['a', 'workspace', 'file:./a'], ['c', 'workspace', 'file:./c'],
    ['b', 'peer', '2'], ['d', 'dev', '4']])
  n.workspaces = new Map([['c', './other']])
  t.equal(n.edgesOut.get('a').type, 'peerOptional')
  n.sourceReference = { globalTop: true, isTop: true, path: '/src' }
  n.package = { peerDependencies: { a: '1' }, devDependencies: { d: '1' } }
  t.strictSame(entries(), [['c', 'workspace', 'file:./other'], ['a', 'peer', '1']])
  n.sourceReference.globalTop = false
  n.package = n.package
  t.equal(n.edgesOut.get('d').type, 'dev')
  t.strictSame(reloads, [true, true, true])
  t.throws(() => { n.package = null }, { message: 'setting Node.package to non-object' })
  const plain = init(() => {})
  plain.package = 4
  t.strictSame(plain.package, {})
  t.end()
})
