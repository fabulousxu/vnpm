'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const api = require('../../workspaces/arb-hash.cjs')
const { send } = require('../../workspaces/binary.cjs')

const tests = async (compare, protect) => {
  const types = ['mjs', 'cjs', 'js', '', null, undefined, true, 42, [], { f: 'cjs' },
    'x\ny', '\udc00', '格式', Symbol('x')]
  const bytes = [Buffer.alloc(0), Buffer.from('hello\n'), Buffer.from('\uFEFFx\r\n'),
    Buffer.from([0, 127, 128, 255]), Uint8Array.of(1, 3), new Uint8Array(1000).subarray(5, 300),
    new Uint8ClampedArray(4), new ArrayBuffer(0), null, undefined, [1, 2], {}, 1, 'bad']
  for (const type of types) {
    for (const value of bytes) {
      await compare(lib => lib.hashFile(type, value))
    }
  }
  for (const size of [1, 255, 256, 511, 512, 513, 1024, 16383, 65536, 65537, 1048577]) {
    const body = Buffer.alloc(size)
    for (let i = 0; i < size; i++) {
      body[i] = (i * 73) % 256
    }
    const copy = Buffer.from(body)
    const result = await compare(lib => {
      const mjs = lib.hashFile('mjs', body)
      const cjs = lib.hashFile('cjs', body)
      assert.match(mjs, /^sha512-[a-zA-Z0-9+/]{86}==$/)
      assert.notEqual(mjs, cjs)
      assert.equal(mjs, lib.hashFile('mjs', copy))
      assert.deepEqual(body, copy)
      return [mjs, cjs]
    })
    assert.equal(result.state.error, undefined)
  }
  for (const type of [null, false, [], {}, 2]) {
    const result = await protect(() => send('arb.hashFile', type, Buffer.from('x')))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-hash', 'npm-extension', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
