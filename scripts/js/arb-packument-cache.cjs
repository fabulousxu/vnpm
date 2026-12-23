'use strict'

const assert = require('node:assert/strict')
const { getHeapStatistics } = require('node:v8')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Cache = require('../../workspaces/arborist/lib/packument-cache.js')
const heap = Math.floor(getHeapStatistics().heap_size_limit)

const options = (heapFactor, maxEntryFactor, sizeKey) => C => {
  const c = new C({ heapFactor, maxEntryFactor, sizeKey })
  return [c.maxSize, c.maxEntrySize, c.size, c.calculatedSize, c.sizeCalculation.name, c.dispose.name,
    c.set.length, c.has.length, c.constructor.name, Object.getOwnPropertyNames(C.prototype)]
}

const weight = (lengths, fail, insert) => (C, effects) => {
  const key = Symbol('bytes')
  const c = new C({ sizeKey: key })
  let i = 0
  const item = { get [key] () {
    effects.push(i)
    if (i === fail) {
      throw new Error('read ' + i)
    }
    return lengths[i++ % lengths.length]
  } }
  if (!insert) {
    return c.sizeCalculation(item)
  }
  const returned = c.set('p', item)
  return [returned === c, c.size, c.calculatedSize, c.has('p'), c.get('p') === item]
}

const scenario = (mask, entries) => (C, effects) => {
  const c = new C({ heapFactor: 256.5 / heap, maxEntryFactor: mask & 1 ? 1 : 0.5, sizeKey: 'n' })
  const value = n => ({ n, data: { n } })
  const values = entries.map(value)
  const keys = ['a', 'b', 'c', 'd']
  const capture = () => effects.push([c.size, c.calculatedSize, [...c.keys()], [...c.rkeys()],
    [...c.values()].map(v => values.indexOf(v)), keys.map(k => c.has(k))])
  const set = (k, i) => {
    const status = {}
    assert.equal(c.set(k, values[i], { status, noDisposeOnSet: !!(mask & 2) }), c)
    assert.equal(status.cache, c)
    assert.equal(status.value, values[i])
    // The two LRU classes come from distinct module instances. Preserve
    // the full status, its owning cache identity and all own descriptors
    // without comparing unrelated closures by JS reference equality.
    const fields = Reflect.ownKeys(c).map(name => {
      const descriptor = Object.getOwnPropertyDescriptor(c, name)
      const { value, ...attributes } = descriptor
      const data = typeof value === 'function'
        ? [value.name, value.length, value.constructor.name] : value
      return [name, attributes, data]
    })
    effects.push({ ...status, cache: [c.constructor.name, c instanceof C, fields] })
    capture()
  }
  for (const [i, k] of keys.entries()) {
    set(k, i)
  }
  if (mask & 4) {
    effects.push(c.get('b') === values[1])
  }
  if (mask & 8) {
    effects.push(c.delete('c'))
  }
  set('a', mask & 16 ? 0 : 2)
  if (mask & 32) {
    c.clear()
    capture()
  }
  set('b', 1)
  set('c', 3)
  return c.calculatedSize
}

const tests = async (compare, protect) => {
  const factors = [undefined, null, false, '0.1', 0, 0.125, 0.5, 1, 2, -0.5, 0.01 / heap,
    987.01 / heap, Infinity, NaN, 'not numeric', {}, 2n, Symbol('factor')]
  for (const f of factors) {
    for (const g of factors) {
      await compare(options(f, g, 'n'))
    }
  }
  const lengths = [undefined, null, '', '1', '10001', 'x', false, true, 0, -1, 1, 1.5,
    9999, 9999.5, 10000, 10001, 999998, 999999, 999999.9, 1000000, 1000001, NaN, Infinity,
    [], {}, 12n, Symbol('length')]
  for (const first of lengths) {
    for (const second of lengths) {
      for (const insert of [true, false]) {
        await compare(weight([first, second, first, second], -1, insert))
      }
    }
    for (let fail = 0; fail < 6; fail++) {
      await compare(weight([first], fail, true))
    }
  }
  let accepted = 0
  for (let mask = 0; mask < 64; mask++) {
    for (let offset = 0; offset < 32; offset++) {
      const row = await compare(scenario(mask, [1 + offset, 65 - offset, 32 + offset, 33 + offset]))
      assert.equal(row.state.error, undefined)
      accepted++
    }
  }
  assert.equal(accepted, 2048)
  for (const input of [[], {}, false, 'heap', -1, [null, 1], ['unknown', 1], ['double', -1],
    ['estimate', 1.5], ['bypass', Number.MAX_SAFE_INTEGER], Number.MAX_SAFE_INTEGER + 1]) {
    const { state } = await protect(() => call('arb.packumentCache', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-packument-cache', 'packument-cache', Cache, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
