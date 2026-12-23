'use strict'

// node.js: node.pkgid, node.version, ancestry, isRegistryDependency,
// check if a node is in a node_modules folder or not.
const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const info = require('../../workspaces/arb-node-info.cjs')
const Native = info(() => {})

const read = (C, key, receiver) => Object.getOwnPropertyDescriptor(C.prototype, key).get.call(receiver)
const graph = (size, store, global) => (C, effects) => {
  const nodes = []
  for (let i = 0; i < size; i++) {
    const node = Object.create(C.prototype)
    const parent = nodes[i - 1] || null
    const fs = !!(store & (1 << i))
    const children = new Map()
    if (i % 2 === 0) {
      children.set('even', node)
    }
    children.set('n' + i, node)
    Object.defineProperties(node, {
      parent: { value: fs ? null : parent }, fsParent: { value: fs ? parent : null },
      isProjectRoot: { value: !i }, global: { value: global },
      children: { value: { get (key) { effects.push([i, key]); return children.get(key) } } },
    })
    nodes.push(node)
  }
  const node = nodes.at(-1)
  const ref = item => nodes.indexOf(item)
  assert.ok(node.isDescendantOf(node))
  return [node.depth, node.isTop, node.isFsTop, node.globalTop, ref(node.resolveParent), ref(node.top),
    ref(node.fsTop), Array.from(node.ancestry(), ref), nodes.map(p => p.isDescendantOf(node)),
    ['even', 'n0', 'n1', 'missing'].map(key => ref(node.resolve(key)))]
}
const tests = async (compare, protect) => {
  const values = [undefined, '', null, 'foo', '@org/name', 'alias', 'β', 0, 1]
  for (const name of values) {
    for (const version of values) {
      for (const folder of values) {
        for (const isProjectRoot of [false, true]) {
          await compare((C, effects) => {
            const node = { package: { name, version }, isProjectRoot,
              get name () { effects.push('lookup'); return folder } }
            return ['version', 'packageName', 'pkgid'].map(key => read(C, key, node))
          })
        }
      }
    }
  }
  for (const prefix of ['/', '/p/', './', '//', 'folder/', '/a/b/', '', '/a//']) {
    for (const mid of ['node_modules/', 'NODE_MODULES/', '', 'mod/']) {
      for (const target of ['a', '@s/a', '@s/a/', 'a/b', '@s', '@s/p/a', '', 'α', 'a//']) {
        for (const name of ['a', '@s/a', '', '@s', '@s/p/a', 'α']) {
          await compare(C => C.prototype.inNodeModules.call({ realpath: prefix + mid + target, name }))
        }
      }
    }
  }
  for (let size = 1; size <= 9; size++) {
    for (let mask = 0; mask < 2 ** (size - 1); mask++) {
      for (const global of [true, false]) {
        await compare(graph(size, mask << 1, global))
      }
    }
  }
  const specs = ['^1', '1.0.0', 'latest', 'npm:p@*', 'file:../p', 'link:foo', 'https://example.invalid/a',
    'invalid tag', '*', 'git+https://example.invalid/repo.git', '@s/name@next', '']
  for (const first of specs) {
    for (const second of specs) {
      await compare((C, effects) => {
        const edgesIn = new Set([first, second].map(value => ({
          get spec () { effects.push(value); return value },
        })))
        return read(C, 'isRegistryDependency', { edgesIn })
      })
    }
  }
  await compare(C => read(C, 'isRegistryDependency', { edgesIn: new Set() }))
  for (const data of [false, [], {}, ['id', 4], ['container', '', '', '', '', '']]) {
    const { state } = await protect(() => call('arb.nodeInfo', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-info', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
