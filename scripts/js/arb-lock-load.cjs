'use strict'

// workspaces/arborist/test/shrinkwrap.js: static load/reset, version
// selection, legacy recovery, repeated initialization and pending nodes.
const assert = require('node:assert/strict')
const { readFileSync, mkdirSync, writeFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { run } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const bridge = require('../../workspaces/bridge.cjs')
const Native = require('../../workspaces/arborist/lib/shrinkwrap.js')

const view = s => {
  const { loadingError: e, yarnLock: yarn, data } = s
  const symbols = data && Object.getOwnPropertySymbols(data)
    .map(key => [Symbol.keyFor(key), Object.getOwnPropertyDescriptor(data, key)])
  // A module-local Symbol('null') cannot be === the one allocated
  // by another module. Assert its identity inside each implementation.
  const copy = value => Object.create(Object.getPrototypeOf(value), Object.getOwnPropertyDescriptors(value))
  const state = copy(s)
  if (yarn && typeof yarn.subkey === 'symbol') {
    assert.equal(yarn.subkey, new yarn.constructor().subkey)
    assert.equal(Symbol.keyFor(yarn.subkey), undefined)
    state.yarnLock = copy(yarn)
    state.yarnLock.subkey = [typeof yarn.subkey, yarn.subkey.description, String(yarn.subkey)]
  }
  return [state, e && [e.name, e.message, e.systemError?.message],
    yarn && [...yarn.entries], symbols, JSON.stringify(data)]
}

const add = (row, mask) => (C, effects) => {
  const s = new C()
  s.reset()
  const loc = mask & 1 ? 'node_modules/x' : ''
  const node = {
    name: 'x', packageName: 'x', package: { version: '1.2.3', _integrity: 'old' },
    path: resolve(loc), version: mask & 2 ? '' : '1.2.3', realpath: resolve(loc),
    resolved: mask & 4 ? null : mask & 8 ? 'https://example.test/x.tgz' : undefined,
    integrity: mask & 16 ? null : mask & 32 ? 'digest' : undefined,
  }
  node.root = node
  if (row) {
    s.data.packages[loc] = structuredClone(row)
  }
  const trace = new Proxy(node, {
    get (target, name) {
      effects.push(['get', String(name)])
      return name === 'root' ? trace : target[name]
    },
    set (target, name, value) {
      effects.push(['set', name, value])
      target[name] = value
      return true
    },
  })
  const added = s.add(trace)
  const initial = shape(s.data)
  node.package.deprecated = 'updated'
  if (mask & 64) {
    s.delete(node.path)
  }
  if (mask & 128) {
    s.reset()
  }
  const a = s.get(node.path)
  const b = s.get(node.path)
  return [added, initial, s.tree === trace, s.data, a, b, a === b, node.integrity, node.resolved]
}

const tests = async (compare, protect) => {
  const cases = JSON.parse(readFileSync('fixture.json'))
  for (const { path, version, hidden } of cases) {
    const options = { path, lockfileVersion: version, hiddenLockfile: hidden }
    await compare(async C => view(await C.load(options)))
    await compare(async C => view(await C.reset(options)))
    await compare(async C => {
      const s = new C(options)
      return [await s.loadFiles, await s.resetFiles]
    })
  }
  for (const lockfileVersion of [null, undefined, false, 0, -1, 2, 5, NaN, '2.3', ' 02 ', 'x', {}]) {
    for (const hiddenLockfile of [false, true, null, 1]) {
      await compare(C => {
        const options = { lockfileVersion, hiddenLockfile, resolveOptions: { x: 2 }, indent: 0, newline: '' }
        const s = new C(options)
        const before = shape(s)
        s.reset()
        return [C.name, C.length, C.defaultLockfileVersion, C.keyOrder, C.keyOrder === C.keyOrder,
          before, view(s), s.resolveOptions === options.resolveOptions]
      })
    }
  }
  for (const method of ['add', 'get', 'delete']) {
    await compare(C => new C()[method]({}))
  }
  for (const row of [null, {}, { version: '1.2.3' }, { version: '2.0.0', integrity: 'diff' },
    { integrity: 'digest', resolved: 'https://example.test/x.tgz', version: '1.2.3' },
    { resolved: 'file:../dir', integrity: 'old' }, { integrity: 'diff', resolved: 'file:x.tgz' }]) {
    for (let mask = 0; mask < 256; mask++) {
      await compare(add(row, mask))
    }
  }
  for (const raw of ['{', 'null', '{"lockfileVersion":1}', '{"lockfileVersion":5}', '{}']) {
    await compare(async (C, effects) => {
      const files = [[raw, 'x@*:\n  version "1.0.0"\nbad\n'], ['{}', '']]
      class Sequence extends C {
        get loadFiles () {
          return Promise.resolve(files.shift())
        }
      }
      const s = new Sequence()
      const result = []
      for (let i = 0; i < 2; i++) {
        try {
          assert.equal(await s.load(), s)
        } catch (error) {
          if (error instanceof assert.AssertionError) {
            throw error
          }
          effects.push([error.name, error.code, error.message])
        }
        result.push(shape(view(s)))
      }
      return result
    })
  }
  for (const raw of [null, 'not json', 'false', '{"name":"x","version":"1.0.0","directories":{"bin":"bin"}}']) {
    const path = resolve('pkg-' + String(raw).length)
    mkdirSync(resolve(path, 'bin'), { recursive: true })
    writeFileSync(resolve(path, 'bin/x'), '')
    writeFileSync(resolve(path, 'package-lock.json'), '{"dependencies":{}}')
    if (raw) {
      writeFileSync(resolve(path, 'package.json'), raw)
    }
    await compare(async C => view(await C.load({ path })))
  }
  for (const data of [[], ['future'], ['future', 9], ['arg'], {}]) {
    const { state } = await protect(() => call('arb.lockLoad', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
  for (const input of [null, 'relative/path']) {
    const { state } = await protect(() => bridge.call('arb.lockRoot', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-load', 'shrinkwrap', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
