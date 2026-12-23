'use strict'

// Compare full state and bytes on all lock and graph fixtures used by
// the CLI. Both sides receive fresh objects from the same pinned Node
// and Link constructors, which are inputs to the operation under test.
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { Node, Link } = old('@npmcli/arborist')
const calcDepFlags = old('@npmcli/arborist/lib/calc-dep-flags.js')
const Real = old('@npmcli/arborist/lib/shrinkwrap.js')
const Native = require('../../workspaces/arborist/lib/shrinkwrap.js')
const Yarn = require('../../workspaces/arborist/lib/yarn-lock.js')
const OriginalYarn = old('@npmcli/arborist/lib/yarn-lock.js')

const state = s => {
  const meta = s.commit()
  return [shape(meta), shape(s.data), s.lockfileVersion, s.data === meta, s.data.packages === meta.packages,
    s.data.dependencies === meta.dependencies, Object.getOwnPropertySymbols(meta).map(Symbol.keyFor)]
}
const graph = input => C => {
  const { ideal: { nodes, links, ws }, version, hidden, omitResolved, inert, ext, module } = structuredClone(input)
  const root = new Node({ path: '/p', pkg: nodes[''] })
  if (ws) {
    root.workspaces = new Map(Object.entries(ws))
  }
  for (const [loc, pkg] of Object.entries(nodes)) {
    if (loc) {
      const n = new Node({ root, path: '/p/' + loc, pkg, integrity: pkg.integrity, resolved: pkg.resolved })
      if (pkg.patched) {
        n.patched = pkg.patched
      }
      if (inert?.includes(loc)) {
        n.inert = true
      }
    }
  }
  for (const [loc, dest] of Object.entries(links || {})) {
    const target = root.inventory.get(dest)
    new Link({ path: '/p/' + loc, target, pkg: target.package })
  }
  calcDepFlags(root)
  const s = new C({ path: '/p', lockfileVersion: version, hiddenLockfile: hidden,
    resolveOptions: { omitLockfileRegistryResolved: omitResolved } })
  s.reset()
  s.tree = root
  if (ext) {
    s.packageExtensionsHash = ext
  }
  if (module) {
    s.npmExtensionHash = module
  }
  s.yarnLock = new (C === Real ? OriginalYarn : Yarn)()
  const first = state(s)
  const raw = s.toString()
  const y = s.yarnLock.toString()
  return [first, raw, y, s.toJSON(), JSON.stringify(s)]
}

const selected = mask => (C, events) => {
  const s = new C({ lockfileVersion: mask % 5, hiddenLockfile: !!(mask & 512) })
  s.reset()
  const loc = ['node_modules', 'node_modules/x', 'a/node_modules', 'workspace', 'abc/node_modules/y'][mask % 5]
  const tree = { root: null, isRoot: true, package: {}, realpath: s.path, path: s.path, name: 'root',
    edgesIn: new Set(), edgesOut: new Map(), children: new Map() }
  tree.root = tree
  tree.target = tree
  const node = {
    location: mask & 1 ? '' : loc, path: resolve(s.path, loc), extraneous: mask & 2, isRoot: mask & 4,
    fsParent: mask & 8 ? { isRoot: mask & 16 } : null,
    inert: mask & 32, package: { version: mask & 64 ? '1.2.3' : null },
    get patched () { events.push('patched'); return mask & 128 },
    packageExtensionsApplied: mask & 256,
  }
  tree.inventory = new Map([['', tree], [loc, node]])
  s.tree = tree
  return [state(s), state(s)]
}

const tests = async (compare, protect) => {
  const { locks, graphs } = JSON.parse(readFileSync('fixture.json'))
  for (const { path, version, hidden } of locks) {
    await compare(async C => {
      const s = await C.load({ path, lockfileVersion: version, hiddenLockfile: hidden })
      return [state(s), s.toString(), s.toString({ format: false })]
    })
  }
  for (const input of graphs) {
    await compare(graph(input))
  }
  for (let mask = 0; mask < 1024; mask++) {
    await compare(selected(mask))
  }
  for (const method of ['commit', 'toJSON', 'toString']) {
    await compare(C => new C()[method]())
  }
  for (const lockfileVersion of [undefined, 1, 2, 3, 4, 'future']) {
    for (const stateKey of ['patched', 'packageExtensionsApplied', 'npmExtensionApplied', 'none']) {
      await compare(C => {
        const s = new C({ lockfileVersion })
        s.reset()
        const node = { path: resolve('node_modules/x'), package: { version: '1' }, [stateKey]: true }
        s.add(node)
        return [state(s), state(s), s.get(node.path)]
      })
    }
  }
  for (const data of [false, [], ['upgrade', null, '1'], ['dependency', 3], ['conversion', '', true, '']]) {
    const { state } = await protect(() => call('arb.lockCommit', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-commit', 'shrinkwrap', Native, tests, Real)
  .catch(error => { console.error(error); process.exitCode = 1 })
