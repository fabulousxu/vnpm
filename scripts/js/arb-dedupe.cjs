'use strict'

const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')

const trial = (mask, stop) => async (Api, effects) => {
  const marker = {}
  const fail = new Error('failure at ' + stop)
  const map = new Map()
  const sizes = [0, 1, 2, 3, 255, 10000, 0xffffffff]
  const keys = ['pkg', '@scope/child', null, undefined, {}, Symbol('name'), {}, 'toString', '__proto__']
  if (mask & 1) {
    keys.reverse()
  }
  if (!(mask & 2)) {
    keys.length = (mask >> 2) % 5
  }
  for (const [i, key] of keys.entries()) {
    map.set(key, sizes[(mask + i) % sizes.length])
  }
  const action = (label, ...args) => {
    effects.push([label, ...args])
    if (stop === label) {
      throw fail
    }
  }
  const tree = {
    get inventory () {
      action('get')
      return {
        query (name, key) {
          assert.equal(name, 'name')
          if (arguments.length === 1) {
            action('keys')
            return map.keys()
          }
          assert(map.has(key))
          const index = keys.indexOf(key)
          action('query', index)
          return { get size () {
            action('size', index)
            return map.get(key)
          } }
        },
      }
    },
  }
  const initial = { marker, preferDedupe: false, update: { names: ['previous'] }, extra: 23 }
  const supplied = { update: { all: true }, preferDedupe: false, extra: 42 }
  const arb = new Api({ offline: true, ignoreScripts: true, ...initial })
  arb.loadVirtual = () => {
    action('sync')
    if (mask & 4) {
      effects.push(['miss'])
      return Promise.reject(new Error('missing lock'))
    }
    return Promise.resolve(tree)
  }
  arb.loadActual = async () => {
    action('actual')
    return tree
  }
  arb.reify = async options => {
    assert.notEqual(options, arb.options)
    assert.equal(options.preferDedupe, true)
    assert.equal(options.marker, marker)
    assert.deepEqual(Object.keys(options.update), ['names'])
    const selected = keys.filter(key => map.get(key) > 1)
    assert.equal(selected.length, options.update.names.length)
    selected.forEach((key, i) => assert.equal(options.update.names[i], key))
    action('install', Object.keys(options), options.extra, options.update.names.map(key => keys.indexOf(key)))
    return tree
  }
  try {
    const task = mask & 8 ? arb.dedupe(supplied) : arb.dedupe()
    assert(task instanceof Promise)
    assert.equal(await task, tree)
    return true
  } catch (error) {
    assert.equal(error, fail)
    throw error
  } finally {
    assert.equal(arb.options.preferDedupe, false)
    assert.deepEqual(initial.update, { names: ['previous'] })
    assert.deepEqual(supplied, { update: { all: true }, preferDedupe: false, extra: 42 })
    assert.equal(arb.options.update, initial.update)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; ++mask) {
    for (const stop of [null, 'sync', 'actual', 'get', 'keys', 'query', 'size', 'install']) {
      const { effects, state } = await compare(trial(mask, stop))
      const failed = stop && effects.some(row => row[0] === stop)
      assert.equal(!!state.error, !!failed)
      assert.equal(effects.some(row => row[0] === 'actual'), !!(mask & 4) && stop !== 'sync')
      assert.equal(effects.filter(row => row[0] === 'install').length, +(!failed || stop === 'install'))
    }
  }
  for (const bad of [null, true, {}, 'x', 1, [null], [false], ['3'], [1, -1], [2, 1.5], [[]], [{}]]) {
    const { state } = await protect(() => call('arb.dedupe', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-dedupe', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
