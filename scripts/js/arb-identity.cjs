'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/registry-package-name.js')
const { call } = require('../../workspaces/arb-client.cjs')

const parent = (extra = {}) => ({
  errors: [], realpath: '/app', edgesOut: new Map(), ...extra,
})
const edge = (name, spec, flags = {}) => ({ valid: true, name, spec, from: parent(), ...flags })
const root = () => parent({ isProjectRoot: true })
const workspace = () => parent({ isWorkspace: true })
const peer = { peer: true }
const names = (api, node) => {
  const result = api.getRegistryPackageNames(node)
  if (result === null) {
    return null
  }
  assert.equal(Object.getPrototypeOf(result), Set.prototype)
  return [...result]
}

const tests = async (compare, protect, contrast) => {
  const cases = [
    edge('a', '^1'), edge('b', 'latest', { from: root() }), edge('a', '*', { from: workspace() }),
    edge('peer', '*', peer), edge('a', 'npm:@s/pkg@1', peer),
    edge('a', 'npm:b@1'), edge('alias', 'npm:@j/p@latest', { from: root() }),
    edge('c', 'npm:a@2', { from: workspace() }), edge('peer2', 'npm:real@1', peer),
    edge('p', 'file:../p', { valid: false }), edge('x', 'file:../p'), edge('z', 'bad tag'),
    edge('other', 'https://mirror.example/x.tgz'), edge(undefined, '*'),
  ]
  for (const a of cases) {
    for (const b of cases) {
      for (const c of cases) {
        await compare(api => names(api, { edgesIn: new Set([a, b, c]) }))
      }
    }
  }
  for (const bundled of [true, false]) {
    for (const conditional of [true, false]) {
      for (const accept of [undefined, '*']) {
        for (const version of ['1.1.2', '2.1.1', undefined]) {
          for (const spec of ['1', '2', 'bad tag', 'npm:@override/p@1', 'file:../p', 'a/b#next']) {
            for (const rawSpec of ['*', 'npm:original@^1', 'file:../c', 'bad tag']) {
              await compare(api => {
                const from = root()
                const overrides = conditional ? { keySpec: '^1.0' } : undefined
                const e = edge('alias', spec, { from, rawSpec, accept, overrides })
                const result = names(api, {
                  name: 'alias', packageName: 'untrusted', package: { name: 'untrusted' },
                  version, edgesIn: [e], inDepBundle: bundled,
                })
                return [result, from.errors.map(err => [err.name, err.message, err])]
              })
            }
          }
        }
      }
    }
  }

  for (const edgesIn of [null, {}, undefined, [], new Set(), [edge('slot', 'npm:real@1')],
    [edge('slot', '1', { valid: false })], [edge('x', 'npm:./x')], [edge('x', 'git+file:/src')],
    [edge('x', 'foo:bar')], [edge('a', '*'), edge('b', 'file:a')]]) {
    await compare(api => {
      const other = [edge('other', '1')]
      const from = { edgesIn, name: '@self/reported', isRegistryDependency: true }
      const via = { edgesIn: other }
      const to = {}
      const result = [names(api, from), api.carryRegistryPackageNames(from, via)]
      from.edgesIn = other
      result.push(names(api, via), api.carryRegistryPackageNames(via, to), names(api, to))
      api.carryRegistryPackageNames(from, via)
      return result.concat([names(api, from), names(api, via), names(api, to)])
    })
  }

  for (const spec of ['*', 'npm:@scope/real@1', 'file:x', 'bad tag']) {
    for (const peer of [true, false]) {
      for (const inDepBundle of [true, false]) {
        for (const valid of [true, false]) {
          await compare((api, effects) => {
            const proxy = (id, value) => new Proxy(value, {
              get (target, key) {
                effects.push(id + '.' + String(key))
                assert.notEqual(key, 'package')
                return target[key]
              },
            })
            const from = proxy('from', workspace())
            const e = proxy('edge', edge('x', spec, { peer, valid, from, rawSpec: '^1' }))
            return names(api, proxy('node', { edgesIn: [e, e], inDepBundle }))
          })
        }
      }
    }
  }

  for (const depth of [1, 2, 5]) {
    const { js, candidate } = await contrast(api => {
      let node = { edgesIn: [edge('slot', 'npm:@source/p@1', { from: root() })] }
      for (let i = 0; i < depth; i++) {
        const next = {}
        api.carryRegistryPackageNames(node, next)
        node = next
      }
      const set = api.getRegistryPackageNames(node)
      set.clear()
      set.add('@other/q')
      return names(api, node)[0]
    })
    assert.equal(js.state.value[1], '@other/q')
    assert.equal(candidate.state.value[1], '@source/p')
  }
  for (const bad of [null, ['names'], ['field', false], ['names', [null]],
    ['names', [['', false, true, false]]], ['peer', true, 1], ['names', [['a', false, 0, false]]]]) {
    const { state } = await protect(() => call('arb.identity', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-identity', 'registry-package-name', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
