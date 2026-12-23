'use strict'

// test/node.js, virtual filesystem parents, replacing, attaching, detaching
// and loading children in arbitrary order. The complete Node object and
// its real indexes are under test here, including both ends of each edge.
const assert = require('node:assert/strict')
const { inspect } = require('node:util')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/node.js')

const capture = all => {
  const id = n => n === undefined ? -2 : n === null ? -1 : all.indexOf(n)
  const ids = set => Array.from(set, id)
  return all.map(n => [
    n.name, n.path, n.realpath, n.location, n.packageName, n.version, n.depth, n.global, n.isRoot,
    id(n.parent), id(n.fsParent), id(n.root), id(n.resolveParent), id(n.top), id(n.fsTop),
    [...n.children].map(([k, v]) => [k, id(v)]), ids(n.fsChildren), ids(n.tops), ids(n.linksIn),
    [...n.inventory].map(([k, v]) => [k, id(v)]),
    [...n.inventory.query('realpath')].map(path => [path, ids(n.inventory.query('realpath', path))]),
    [...n.edgesOut].map(([name, e]) => [name, e.type, e.rawSpec, id(e.to), id(e.from), e.error]),
    [...n.edgesIn].map(e => [e.name, id(e.to), id(e.from)]),
  ])
}

const attached = (mask, operation) => (Node, effects) => {
  const meta = { add (node) { effects.push(['add', node.name, node.location, node.path]) },
    delete (path) { effects.push(['remove', path]) },
    addEdge (edge) { effects.push(['edge', edge.name, edge.from.location]) } }
  const a = new Node({ path: '/a', meta: mask & 1 ? meta : null, global: !!(mask & 2),
    pkg: { dependencies: { x: '*', b: '*' } } })
  const b = new Node({ path: '/b', pkg: { dependencies: { x: '*' } } })
  const dir = mask & 4 ? '/a/lib' : '/a/node_modules/x'
  const makeX = () => new Node({ root: a, path: dir, name: 'x',
    pkg: { name: 'x', version: '1.0.0', dependencies: { y: '*', q: '*' } } })
  const makeY = () => new Node({ root: a, path: dir + '/node_modules/y',
    pkg: { name: 'y', version: '1.2.0', dependencies: { x: '*' } } })
  const makeZ = () => new Node({ root: a, path: dir + '/lib/z', pkg: { name: 'z' } })
  const z = mask & 8 ? makeZ() : null
  const y = mask & 16 ? makeY() : null
  const x = makeX()
  const all = [a, b, x, y || makeY(), z || makeZ(), new Node({ parent: a, name: 'q' })]
  if (mask & 32) {
    all.push(new Node({ parent: b, name: 'x', pkg: { name: 'x', version: '2.0.0' } }))
  }
  const before = capture(all)
  switch (operation) {
    case 0: x.root = null; break
    case 1: x.parent = b; break
    case 2: x.fsParent = b; break
    case 3: x.root = b; break
    case 4: all[3].parent = b; break
    case 5: all[4].root = all[5]; break
    case 6: all.push(makeX()); break
    case 7: {
      const replacement = new Node({ path: '/replacement', name: 'x', pkg: { name: 'other' } })
      all.push(replacement)
      x.replaceWith(replacement)
      break
    }
  }
  return [before, capture(all)]
}
const constructors = (path, name, flags) => Node => {
  const pkg = { name, version: '1.2.3', dependencies: { x: '*' }, peerDependencies: { p: '1' } }
  const n = new Node({ path, pkg, dummy: !!(flags & 1), global: !!(flags & 2), legacyPeerDeps: !!(flags & 4) })
  const root = new Node({ path: '/actual' })
  const initial = capture([n])
  n.root = root
  const second = capture([root, n])
  n.parent = root
  return [initial, second, capture([root, n])]
}
const tests = async (compare, protect) => {
  for (let i = 0; i < 64; i++) {
    for (let op = 0; op < 8; op++) {
      const result = await compare(attached(i, op))
      assert.ok(result.state.value, JSON.stringify(result.state.error))
    }
  }
  for (const path of ['/a', '/', '/a/@s/p', '/r/nested/a', null]) {
    for (const name of ['p', 'abc', null]) {
      for (let flags = 0; flags < 8; flags++) {
        await compare(constructors(path, name, flags))
      }
    }
  }
  for (const spec of ['a@1', '^1.2', 'b', '*', 'latest', 'file:../d', 'a@npm:b@1']) {
    await compare(Node => {
      const p = new Node({ path: '/p', pkg: { name: 'p', dependencies: { a: '^1', other: '2' } },
        children: [{ name: 'a', pkg: { name: 'a', version: '1.2.3' } }],
        fsChildren: [{ path: '/p/f', pkg: { name: 'f' } }] })
      const a = p.resolve('a')
      return [a.satisfies(spec), a.satisfies(p.edgesOut.get('a')), a.matches(a),
        JSON.stringify(p), inspect(p), a.explain(), capture([p, a, ...p.fsChildren])]
    })
  }
  for (const data of [false, {}, [], ['child'], ['child', '', null]]) {
    const { state } = await protect(() => call('arb.nodeRoot', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-root', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
