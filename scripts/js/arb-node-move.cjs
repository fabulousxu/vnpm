'use strict'

// test/node.js, _changePath, moving between roots, fsParent and replace.
// Stop at the root setter boundary and compare its arguments and the graph
// at the instant of assignment. Full inventory attachment is tested separately.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const slot = require('../../workspaces/arb-node-slots.cjs')
const Native = require('../../workspaces/arb-node-move.cjs')(() => {}, () => {})
const Original = old('@npmcli/arborist/lib/node.js')
const own = Object.getOwnPropertySymbols(new Original({ path: '/p' }))
const named = (symbols, key) => {
  const symbol = symbols.find(s => s.description === key)
  assert.equal(typeof symbol, 'symbol')
  return symbol
}
const js = {
  parent: named(own, '_parent'), fs: named(own, '_fsParent'),
  reload: named(Object.getOwnPropertySymbols(Original.prototype), '_reloadNamedEdges'),
}
const scene = (C, effects, mask) => {
  const keys = C === Native ? slot : js
  const all = []
  const roots = ['/A', '/B'].map(path => ({
    path, realpath: path, inventory: new Set(), tops: new Set(),
    meta: mask & 1 ? {
      add (n) { effects.push(['put', path, n.id, n.path, n.realpath, n.location]) },
      delete (p) { effects.push(['drop', path, p]) },
    } : null,
  }))
  const node = (name, path, index, link = false) => {
    const n = Object.create(C.prototype)
    let root = roots[index]
    Object.defineProperties(n, {
      root: { get () { return root }, set (r) {
        effects.push(['root', n.id, roots.indexOf(r), n.path, n.parent?.id, n.fsParent?.id])
        root = r
      } },
      isLink: { value: link }, isRoot: { value: false, configurable: true },
    })
    Object.assign(n, { id: all.length, name, path, realpath: link ? '/target' : path,
      children: new Map(), fsChildren: new Set(), linksIn: new Set(),
      [keys.parent]: null, [keys.fs]: null,
      [keys.reload] (name) { effects.push(['reload', n.id, name]) } })
    root.inventory.add(n)
    root.tops.add(n)
    all.push(n)
    return n
  }
  const snap = () => [all.map(n => [n.name, n.path, n.realpath, n.location, roots.indexOf(n.root),
    n.parent?.id, n.fsParent?.id, [...n.children].map(([k, c]) => [k, c.id]), [...n.fsChildren].map(c => c.id)]),
  roots.map(r => [[...r.inventory].map(n => n.id), [...r.tops].map(n => n.id)])]
  return { node, snap, keys }
}

const change = (path, mask) => (C, effects) => {
  const { node, snap } = scene(C, effects, mask)
  const x = node(mask & 2 ? 'foo' : 'old', '/A/old', 0, !!(mask & 4))
  if (mask & 8) {
    x.linksIn.add(node('link', '/A/link', 0, true))
    x.fsChildren.add(node('fs', '/A/old/data/fs', 0))
    x.children.set('@a/d', node('d', '/A/old/node_modules/d', 0))
  }
  try {
    x[slot.change](path)
    return snap()
  } finally {
    effects.push(['finally', x.path, x.name])
  }
}
const move = mask => (C, effects) => {
  const { node, snap, keys } = scene(C, effects, mask)
  const x = node('x', mask & 2 ? '/A/node_modules/x' : '/A/f/x', 0, !!(mask & 4))
  const a = node('a', '/A', 0)
  const b = node('b', mask & 8 ? '/A' : '/B', 1)
  if (mask & 16) {
    x[keys.parent] = a
    a.children.set('x', x)
  }
  if (mask & 32) {
    x[keys.fs] = a
    a.fsChildren.add(x)
  }
  const link = node('link', '/B/link', 1, true)
  Object.defineProperty(link, 'target', { value: b })
  const next = [a, b, link, null, x, { realpath: x.realpath, path: '/B', root: b.root },
    undefined, { path: '/A/f', realpath: '/A/f', root: a.root }][mask >> 6 & 7]
  if (mask & 512) {
    x.fsParent = next
  } else {
    x.parent = next
  }
  return snap()
}
const replace = mask => (C, effects) => {
  const { node, snap, keys } = scene(C, effects, mask)
  const x = node('x', '/A/x', 0, !!(mask & 2))
  const a = node('a', '/B', 1)
  const y = node('y', '/B/y', 1, !!(mask & 4))
  const target = node('tar', '/B/target', 1)
  Object.defineProperty(y, 'target', { value: mask & 8 ? target : null })
  if (mask & 16) {
    y[keys.parent] = a
    a.children.set(mask & 32 ? 'x' : 'y', y)
  }
  if (mask & 64) {
    y.children.set('c', node('c', '/B/y/node_modules/c', 1))
  }
  if (mask & 128) {
    Object.defineProperty(y, 'isRoot', { value: true })
  }
  y.replaceWith(x)
  return snap()
}
const tests = async (compare, protect) => {
  for (let i = 0; i < 1024; i++) {
    await compare(move(i))
  }
  for (let i = 0; i < 256; i++) {
    await compare(replace(i))
  }
  for (const dir of ['', '/base/', 'x\\', '/x/node_modules/@x/y/', 'x/', '/n/', 'wrong']) {
    for (const sep of ['/', '\\']) {
      for (const leaf of ['foo', 'foo/', '', '@s/pkg', '@s\\pkg', '@/pkg', '@é/🤖', '@团队/工具', 'a/b', 'x/node_modules',
        'a/node_modules/pkg', '@s/a/b', '@s/pkg/', 'pkg.name', 'x\ny', 'node_modules/foo']) {
        for (let i = 0; i < 16; i++) {
          await compare(change(dir + 'node_modules' + sep + leaf, i))
        }
      }
    }
  }
  for (const invalid of [undefined, null, {}, 42, true]) {
    await compare(change(invalid, 1))
  }
  for (const data of [false, '', {}, [], ['name'], ['name', false]]) {
    const { state } = await protect(() => call('arb.nodeMove', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-node-move', 'node', Native, tests, Original)
  .catch(error => { console.error(error); process.exitCode = 1 })
