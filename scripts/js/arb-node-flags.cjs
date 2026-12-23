'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arb-node-flags.cjs')
const clear = require('../../workspaces/arborist/lib/reset-dep-flags.js')
const originalClear = old('@npmcli/arborist/lib/reset-dep-flags.js')

const keys = ['extraneous', 'dev', 'optional', 'devOptional', 'peer']
const view = (props, effects) => new Proxy(props, {
  get (target, key) {
    effects.push(key)
    return target[key]
  },
})
const read = (C, key, receiver) => Object.getOwnPropertyDescriptor(C.prototype, key).get.call(receiver)
const tests = async (compare, protect) => {
  // shouldOmit must leave unevaluated getters completely untouched.
  for (let mask = 0; mask < 32; mask++) {
    for (let flags = 0; flags < 16; flags++) {
      for (let category = 0; category < 4; category++) {
        await compare((C, effects) => {
          const top = view({ isProjectRoot: !!(category & 1), isWorkspace: !!(category & 2) }, effects)
          const fields = Object.fromEntries(keys.map((name, i) => [name, !!(mask & (1 << i))]))
          const node = view({ ...fields, top }, effects)
          const omitted = new Set(['peer', 'dev', 'optional', 'other'].filter((_, i) => flags & (1 << i)))
          return C.prototype.shouldOmit.call(node, view({
            size: omitted.size, has: name => { effects.push(name); return omitted.has(name) },
          }, effects))
        })
      }
    }
  }
  for (const value of [null, undefined, '', 0, 1]) {
    await compare(C => C.prototype.shouldOmit.call({ top: { isWorkspace: true }, devOptional: value },
      new Set(['other'])))
  }
  for (let mask = 0; mask < 32; mask++) {
    await compare((C, effects) => {
      const scripts = mask & 16 ? null : view({
        install: mask & 1, preinstall: mask & 2, postinstall: mask & 4,
      }, effects)
      return read(C, 'hasInstallScript', { package: view({ hasInstallScript: mask & 8, scripts }, effects) })
    })
  }
  for (const kind of [undefined, 'workspace', 'prod', 'peer']) {
    for (let mode = 0; mode < 6; mode++) {
      for (let id = 0; id < 3; id++) {
        await compare((C, effects) => {
          const node = { packageName: 'a' }
          const root = id === 0 ? node : {}
          node.root = root
          root.target = id === 1 ? node : {}
          const to = [null, undefined, false, node, { target: node }, { target: {} }][mode]
          const edge = kind === undefined ? undefined : view({ type: kind, to }, effects)
          root.edgesOut = { get (name) { effects.push(name); return edge } }
          node.isProjectRoot = read(C, 'isProjectRoot', node)
          return [node.isProjectRoot, read(C, 'isRoot', node), read(C, 'isWorkspace', node)]
        })
      }
    }
  }
  for (let count = 0; count <= 12; count++) {
    await compare((C, effects) => {
      const items = Array.from({ length: count }, (_, i) => new Proxy(Object.create(C.prototype), {
        set (node, key, value) {
          effects.push([i, key, value])
          node[key] = value
          return true
        },
      }))
      for (const item of items) {
        item.unsetDepFlags()
      }
      const reset = C === Native ? clear : originalClear
      const result = reset({ inventory: new Map(items.entries()) })
      return [result, items.map(item => keys.map(k => item[k]))]
    })
  }
  for (const data of [false, [], {}, 1, ['omit']]) {
    const { state } = await protect(() => call('arb.nodeFlags', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-flags', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
