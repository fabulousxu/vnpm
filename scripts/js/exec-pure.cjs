'use strict'

const assert = require('node:assert/strict')
const { networkInterfaces } = require('node:os')
const { appendFileSync } = require('node:fs')
const { setImmediate: tick } = require('node:timers/promises')
const { callSync } = require('../../workspaces/bridge.cjs')
const pure = require('../../workspaces/exec-pure.cjs')
const input = ['/x', '/home', '.', 'x@1.0.0']
const calls = [
  ['exec.initial', ['', ['a'], ['b']]],
  ['exec.lookup', ['/x', '/home', ['a'], ['a'], null, null]],
  ['exec.request', input],
  ['exec.bin', [[['a', '0', true]], 'a']],
  ['exec.find', [input, true, true, null, []]],
  ['exec.scan', [input, false, true]],
  ['exec.test', ['version', '1.0.0', '^1']],
  ['exec.add', [input, { name: 'x', version: '1.0.0', _from: 'x@1.0.0', _id: 'x@1.0.0' }]],
  ['exec.required', [true, false, false]],
  ['exec.plan', ['sh', 'sh', '', ['script', 'a']]],
  ['exec.prompt', [true, false, true]],
]
const listeners = () => ['exit', 'beforeExit'].map(key => process.listenerCount(key))

let protection = 0
const record = data => {
  appendFileSync('exec-pure.jsonl', JSON.stringify({ original: false, data }) + '\n')
  protection++
}

const run = async () => {
  assert.deepEqual(Object.keys(networkInterfaces()), ['lo'])
  const expected = calls.map(args => callSync(...args))
  const previous = listeners()
  for (const count of [1, 2, 8]) {
    await Promise.all(Array.from({ length: count }, (_, index) => pure.invoke(async () => {
      for (const [i, [method, args]] of calls.entries()) {
        const result = pure.callSync(method, args)
        assert.deepStrictEqual(result, expected[i])
        assert.throws(() => pure.callSync(method, null), { code: 'EAPIPROTOCOL' })
        assert.throws(() => pure.callSync('exec.manifest', '/x'), { code: 'EAPIMETHOD' })
        assert.deepEqual(listeners(), previous.map(n => n + 1))
        record({ index, method, args, result })
        await tick()
      }
    })))
    assert.deepEqual(listeners(), previous)
    record([count, previous])
  }
  const failure = new TypeError('expected')
  await assert.rejects(pure.invoke(() => {
    assert.equal(pure.callSync('exec.required', [true, false, false]), true)
    throw failure
  }), e => e === failure)
  assert.deepEqual(listeners(), previous)
  record(['failure', failure.message])
  process.stdout.write(JSON.stringify({ direct: 0, protection }))
}

run().catch(err => { console.error(err); process.exitCode = 1 })
