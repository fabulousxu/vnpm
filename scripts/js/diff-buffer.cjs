'use strict'

const assert = require('node:assert/strict')
const { appendFileSync } = require('node:fs')
const { join } = require('node:path')
const { call } = require('../../workspaces/bridge.cjs')
const format = require('../../workspaces/libnpmdiff/lib/format-diff.js')
const original = require(join(process.argv[2], 'workspaces/libnpmdiff/lib/format-diff.js'))

let direct = 0
let failed = 0
let protection = 0
const capture = async (older, input, task) => {
  let result
  try {
    result = { value: await task() }
  } catch (e) {
    result = { error: { name: e.name, type: e.constructor.name, message: e.message, fields: { ...e } } }
  }
  appendFileSync('buffer.jsonl', JSON.stringify({ original: older, input, result }) + '\n')
  return result
}

const check = async () => {
  for (const name of ['foo.jpg', 'bin.png', 'lib/file.js', 'index']) {
    const text = name === 'index' || name === 'lib/file.js'
    for (const opts of [{}, { color: true }, { diffNameOnly: true }, { diffNoPrefix: true, diffText: true }]) {
      for (const mode of ['100644', '100755']) {
        for (const buffer of [Buffer.alloc(0), Buffer.of(0), Buffer.from([255, 97, 13, 10])]) {
          const pairs = [[buffer, buffer], [buffer, Buffer.from(buffer)], [buffer, Buffer.of(1)],
            [buffer, String(buffer)], [String(buffer), buffer], [buffer, undefined], [undefined, buffer]]
          for (const [a, b] of pairs) {
            const refs = new Map()
            if (a !== undefined) {
              refs.set('a/' + name, { content: a, mode: '100644' })
            }
            if (b !== undefined) {
              refs.set('b/' + name, { content: b, mode })
            }
            const input = { name, opts, mode, a, b, same: a === b }
            const args = { files: new Set([name]), opts, refs, versions: { a: '1.2.3', b: '2.0.1' } }
            const before = await capture(true, input, () => original(args))
            const after = await capture(false, input, () => format(args))
            assert.deepStrictEqual(after, before, JSON.stringify({ direct, input, before, after }))
            if (mode === '100644' && a === b) {
              assert.equal(before.value, '')
            } else if (opts.diffNameOnly) {
              assert.equal(before.value, name)
            } else if (text) {
              assert.deepStrictEqual(before.error, {
                name: 'TypeError', type: 'TypeError', message: 'value.split is not a function', fields: {},
              })
              failed++
            } else {
              assert.match(before.value, /diff --git/)
            }
            direct++
          }
        }
      }
    }
  }
  for (const bad of [0, { type: 'Buffer', data: [] }, [false], null]) {
    const flags = ['3', false, false, false, false, '', '', '']
    const input = [flags, '1', '2', [['x.jpg', [bad, '100644'], null]]]
    const result = await capture(false, input, () => call('diff.format', input))
    assert.equal(result.error.fields.code, 'EAPIPROTOCOL')
    protection++
  }
  console.log(JSON.stringify({ direct, failed, protection }))
}
check().catch(err => { console.error(err); process.exitCode = 1 })
