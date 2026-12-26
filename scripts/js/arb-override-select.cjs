'use strict'

// workspaces/arborist/test/override-set.js: observe every live field
// around matching, including re-entry, a mutating iterator and failures.
const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/override-set.js')

const observe = (method, input, stop = 0) => (C, events) => {
  const interrupt = new Error('interrupt ' + stop)
  const read = key => {
    events.push(key)
    if (events.length === stop) {
      throw interrupt
    }
  }
  const object = (label, fields) => {
    const receiver = {}
    for (const [key, get] of Object.entries(fields)) {
      Object.defineProperty(receiver, key, {
        get () {
          assert.equal(this, receiver)
          read(label + '.' + key)
          return get()
        },
      })
    }
    return receiver
  }
  const stringify = (label, text) => {
    const value = {
      [Symbol.toPrimitive] (hint) {
        assert.equal(this, value)
        read(label + ':' + hint)
        return text
      },
    }
    return value
  }
  const scope = Object.create(C.prototype)
  const name = stringify('name', 'x')
  let probes = 0
  const entries = new Map()
  const rules = ['wrong', 'first', 'second', 'added'].map((label, i) => object(label, {
    name: () => i === 0 ? 'other' : name,
    keySpec: () => {
      if (i === 1) {
        if (input.mutate) {
          entries.delete(2)
          entries.set(3, rules[3])
        }
        return ++probes === 1 ? input.key ?? '1' : input.again ?? '1'
      }
      return i === 2 ? '4' : '6'
    },
    value: () => i === 1 ? '2' : '5',
  }))
  for (const i of [0, 1, 2]) {
    entries.set(i, rules[i])
  }
  const table = {
    * values () {
      assert.equal(this, table)
      read('values')
      try {
        yield * entries.values()
      } finally {
        events.push('close')
      }
    },
  }
  Object.defineProperty(scope, 'ruleset', {
    get () {
      assert.equal(this, scope)
      read('ruleset')
      return table
    },
  })
  let nested = false
  const reenter = () => {
    if (input.nested && !nested) {
      nested = true
      const hit = scope[method]({ name, rawSpec: '4.1.0', version: '4.1.0' })
      assert.equal(hit, rules[2])
    }
  }
  let versions = 0
  const request = object('request', {
    name: () => input.missing ? 'missing' : name,
    rawSpec: () => {
      reenter()
      return input.raw ? stringify('raw', input.raw) : input.raw
    },
    spec: () => stringify('spec', '4.1.0'),
    version: () => {
      reenter()
      return versions++ === 0 ? input.version : input.next ?? input.version
    },
  })
  try {
    const result = scope[method](request)
    if (result === scope || result === null) {
      return result === null ? 'null' : 'scope'
    }
    const index = rules.indexOf(result)
    assert.notEqual(index, -1)
    return index
  } catch (error) {
    if (stop) {
      assert.equal(error, interrupt)
    }
    throw error
  }
}

const tests = async (compare, protect) => {
  const check = async (method, input, expected) => {
    const { effects, state } = await compare(observe(method, input))
    if (expected === 'error') {
      assert(state.error)
    } else {
      const fallback = method === 'getMatchingRule' ? 'null' : 'scope'
      assert.deepEqual(state.value, shape(expected ?? fallback))
    }
    let open = 0
    for (const [index, key] of effects.entries()) {
      if (key === 'close') {
        --open
      } else {
        const i = index + 1
        const cut = await compare(observe(method, input, i))
        assert.equal(cut.state.error.message, 'interrupt ' + i)
        assert.deepEqual(cut.effects, [...effects.slice(0, i), ...Array(open).fill('close')])
        if (key === 'values') {
          ++open
        }
      }
    }
    assert.equal(open, 0)
  }
  for (const [input, expected] of [
    [{ missing: true }], [{ key: '*', raw: 'bad tag' }, 1],
    [{ raw: '1' }, 1], [{ raw: '1.2.3' }, 1], [{ raw: '4' }, 2], [{ raw: '3' }],
    [{ raw: 'npm:y@1' }, 1], [{ raw: 'npm:y@4' }, 2], [{ raw: 'npm:y@next' }, 1],
    [{ raw: 'github:o/r' }], [{ raw: 'github:o/r#semver:' }],
    [{ raw: 'github:o/r#semver:^1' }, 1], [{ raw: 'github:o/r#semver:^4' }, 2],
    [{ raw: 'git+https://example.invalid/o/r#semver:' }],
    [{ raw: 'next' }, 1], [{ raw: 'file:../x' }, 1], [{ raw: 'bad tag' }, 'error'],
    [{ raw: '1', key: '4', again: '1' }, 1], [{ raw: '1', again: 'invalid' }, 'error'],
    [{ raw: '1', nested: true }, 1], [{ raw: '6', mutate: true }, 3],
    ...['', 0, false, null, undefined].map(raw => [{ raw }, 2]),
  ]) {
    await check('getEdgeRule', input, expected)
  }
  for (const method of ['getNodeRule', 'getMatchingRule']) {
    for (const [input, expected] of [
      [{ missing: true }], [{ version: '1.0.0' }, 1], [{ version: '2.0.0' }, 1],
      [{ version: '3.0.0', next: '2.0.0' }, 1], [{ version: '2.0.0', next: '4.0.0' }, 2],
      [{ version: '5.0.0' }, 2], [{ version: '3.0.0' }], [{ version: 'invalid' }],
      [{ version: '1.0.0', nested: true }, 1], [{ version: '6.0.0', mutate: true }, 3],
    ]) {
      await check(method, input, expected)
    }
  }
  const { state } = await protect(() => call('arb.overrides', ['policy', null]))
  assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
}

run('arb-override-select', 'override-set', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
