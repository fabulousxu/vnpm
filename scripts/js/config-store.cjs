'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const tag = '@npmcli/config'
const levels = ['default', 'builtin', 'global', 'user', 'project', 'env', 'cli']
const definitions = {
  x: { default: 'sample', type: String },
  old: { default: false, type: Boolean, deprecated: ' first line\n   second\n   third \n' },
}
const create = (Config, effects, ready = false) => {
  // Exercise storage and the public loaded getter independently of
  // filesystem discovery. Actual load() is covered by its own scenarios.
  class Derived extends Config {
    get loaded () { return ready || super.loaded }
  }
  const opts = { definitions, shorthands: {}, npmPath: process.cwd(), env: {}, argv: [], setEnvs: false,
    flatten (data, flat) {
      effects.push([this === cfg, Object.keys(data)])
      for (const k of Object.keys(data)) {
        flat[k] = data[k]
      }
    } }
  const cfg = new Derived(opts)
  return cfg
}
const config = (use, ready = false) => (Config, opts, effects) => use(create(Config, effects, ready), effects)
const view = (config, key) => [config.find(key), config.get(key), config.isDefault(key),
  levels.map(level => config.get(key, level)), config.get(key, null)]
const test = async (compare, protect) => {
  const check = (use, ready) => compare(tag, config(use, ready))
  await check(c => [Object.keys(c), c.defaults, c.deprecated, Object.keys(c.types), c.loaded,
    c.prefix, c.localPackage, c.home, c.data.size, c.sources.size, c.list.length, c.list !== c.list,
    c.list.map((value, i) => [value === c.data.get(levels[6 - i]).data,
      Object.getPrototypeOf(value) === (c.list[i + 1] || null)])])
  await compare(tag, C => {
    const { types, defaults, deprecated } = C.getTypesFromDefinitions(definitions)
    return [Object.keys(types), types.x === String, types.old === Boolean, defaults, deprecated]
  })
  for (const method of ['get', 'find', 'set', 'delete']) {
    for (const where of ['cli', 'user', 'bad']) {
      await check(c => c[method]('x', where, where))
    }
  }
  for (const method of ['set', 'delete']) {
    await check(c => c.data[method]('user', {}))
  }
  for (const before of ['source', 'loadError', 'raw']) {
    for (const after of ['source', 'loadError', 'raw']) {
      for (const empty of [true, false]) {
        await check((c, effects) => {
          const d = c.data.get('user')
          const first = empty ? before === 'raw' ? {} : null : { id: 1 }
          d[before] = first
          effects.push([d[before] === first, d.valid])
          const second = { id: 2 }
          d[after] = second
          return [d[before] === first, d[after] === second]
        })
      }
    }
  }
  for (let mask = 0; mask < 128; mask++) {
    await check(c => {
      const data = [undefined, 'b', false, 0, null, '', 'cli']
      for (const [i, where] of levels.entries()) {
        if (mask & (1 << i)) {
          c.set('x', data[i], where)
        }
      }
      const result = [view(c, 'x')]
      for (const where of levels.toReversed()) {
        c.delete('x', where)
        result.push(view(c, 'x'))
      }
      return result
    }, true)
  }
  for (const where of [...levels, undefined, null, 1, 'function', {}, 'bad']) {
    for (const method of ['get', 'set', 'delete']) {
      await check(c => method === 'set' ? c.set('old', 'new', where) : c[method]('old', where), true)
    }
  }
  for (const where of levels) {
    await check(c => {
      const layer = c.data.get(where)
      const v = { unstable: true }
      const before = c.flat
      c.set('x', v, where)
      const after = c.flat
      const hit = [c.get('x') === v, after.x === v, c.flat === after, before !== after,
        layer.raw.x === v, layer.valid, c.flat.nodeBin, c.flat.npmBin]
      c.delete('x', where)
      return [hit, !Object.hasOwn(layer.raw, 'x'), !Object.hasOwn(layer.data, 'x'),
        c.flat !== after, c.find('x'), c.flat === c.flat]
    }, true)
  }
  for (const name of ['global', 'other', Symbol('test'), null, { toString: () => 'test' }]) {
    await check(c => {
      c.globalPrefix = '/global'
      c.localPrefix = '/local'
      c.set(name, 'value', 'user')
      return [view(c, name), c.prefix]
    }, true)
  }
  for (const value of [undefined, false, ' a ', ['b', ' c ']]) {
    await check(c => c.parseField(value, 'x'))
  }
  for (const arg of [1, {}, [], false]) {
    const r = await protect(tag, () => call('config.store', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-store.jsonl', { [tag]: candidate }, test)
  .catch(error => { console.error(error); process.exitCode = 1 })
