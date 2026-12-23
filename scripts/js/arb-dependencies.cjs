'use strict'

// add-rm-pkg-deps.js: add/rm also preserve or remove the caller's field
// objects. Observe aliases at each step and the entire sequence of warnings.
const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/add-rm-pkg-deps.js')

const fields = ['devDependencies', 'optionalDependencies', 'dependencies', 'peerDependencies',
  'peerDependenciesMeta', 'bundleDependencies']
const apply = (mask, type, saveBundle, rawSpec) => (api, effects) => {
  const pkg = { name: 'app' }
  const name = 'x'
  for (const [i, field] of fields.entries()) {
    if (mask & (1 << i)) {
      pkg[field] = i === 5 ? ['z', 'A', 'a', 'x', 'x', '1', 'ⓐ', '@s/x']
        : i === 4 ? { x: { optional: !!(mask & 8), other: 2 }, keep: {} }
        : { x: mask & 32 ? undefined : String(i + 1) }
    }
  }
  const refs = fields.map(key => pkg[key])
  const peer = pkg.peerDependenciesMeta?.x
  const record = result => effects.push([
    result === pkg, shape(pkg), shape(refs), peer === pkg.peerDependenciesMeta?.x,
    fields.map((key, i) => [refs[i] === pkg[key], api.hasSubKey(pkg, key, name)]),
  ])
  record(api.add({ pkg, saveType: type, saveBundle, add: [{ name, rawSpec }, { name: '@s/y', rawSpec: '*' }] }))
  record(api.add({ pkg, saveBundle, add: [{ name, rawSpec: '*' }] }))
  record(api.rm(pkg, ['@s/y', 'absent', 'x', 'x']))
  return pkg
}
const tests = async (compare, protect) => {
  await compare(api => [Object.keys(api), Array.from(api.saveTypeMap), api.add.length, api.rm.length,
    api.hasSubKey.length, api.hasSubKey({ deps: Object.create({ x: 3 }) }, 'deps', 'x')])
  for (let mask = 0; mask < 64; mask++) {
    for (const type of [undefined, 'dev', 'optional', 'prod', 'peerOptional', 'peer', 'other']) {
      for (const saveBundle of [false, true]) {
        for (const rawSpec of ['*', '^2', 'file:../local']) {
          await compare(apply(mask, type, saveBundle, rawSpec))
        }
      }
    }
  }
  for (const seed of [{}, { peerDependencies: { x: 'y' } }, { peerDependencies: { x: 1 },
    peerDependenciesMeta: { x: null } }, { bundleDependencies: [] }]) {
    await compare(api => api.add({ pkg: structuredClone(seed), add: [{ name: 'x', rawSpec: '*' }] }))
    await compare(api => api.rm(structuredClone(seed), []))
  }
  await compare(api => {
    const map = api.saveTypeMap
    const pairs = [...map]
    try {
      map.clear()
      map.set('custom', 'testDependencies')
      for (const row of pairs) {
        map.set(...row)
      }
      const pkg = { testDependencies: { x: 'file:x' }, devDependencies: { x: '1' } }
      const added = api.add({ pkg, add: [{ name: 'x', rawSpec: '2' }] })
      return [shape(added), api.rm(pkg, ['x'])]
    } finally {
      map.clear()
      for (const row of pairs) {
        map.set(...row)
      }
    }
  })
  const { state } = await protect(api => {
    const inherited = { optional: false }
    const table = Object.create({ x: inherited })
    api.add({ pkg: { peerDependenciesMeta: table }, saveType: 'peerOptional', add: [{ name: 'x', rawSpec: '1' }] })
    assert.notEqual(table.x, inherited)
    assert.equal(inherited.optional, false)
    assert.equal(table.x.optional, true)
    return Object.hasOwn(table, 'x')
  })
  assert.deepEqual(state.value, ['boolean', true])
  for (const data of [[], {}, ['warning'], ['warning', true, 'prod', 'a'], ['invalid', 'a', 'b', 'c']]) {
    const { state } = await protect(() => call('arb.dependencies', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-dependencies', 'add-rm-pkg-deps', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
