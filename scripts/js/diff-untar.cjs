'use strict'

const { readFileSync, appendFileSync } = require('node:fs')
const { join } = require('node:path')
const assert = require('node:assert/strict')
const upstream = require(join(process.argv[2], 'workspaces/libnpmdiff/lib/untar.js'))
const read = require('../../workspaces/libnpmdiff/lib/untar.js')
const { samples, inputs, peer, invalid } = JSON.parse(readFileSync('fixture.json'))
const tar = (data, prefix) => ({ item: Buffer.from(data, 'base64'), prefix })

let direct = 0
let protection = 0
const compare = async (items, diffFiles) => {
  const run = async original => {
    const task = (original ? upstream : read)(items, { diffFiles })
    assert(task instanceof Promise)
    const { files, refs } = await task
    assert(files instanceof Set)
    assert(refs instanceof Map)
    const result = { names: [...files], entries: [...refs] }
    appendFileSync('untar.jsonl', JSON.stringify({ original, direct, result }) + '\n')
    return result
  }
  const before = structuredClone(items)
  const a = await run(true)
  const b = await run(false)
  assert.deepStrictEqual(b, a)
  assert.deepStrictEqual(structuredClone(items), before)
  direct++
  return b
}
const check = async () => {
  for (const [filter, a, b] of samples) {
    await compare([tar(a, 'a/'), tar(b, 'b/')], filter)
  }
  const standard = direct
  for (const data of inputs) {
    for (const filters of [undefined, ['a', 'z'], ['**/*.md'], ['none']]) {
      const single = await compare(tar(data, 'x:'), filters)
      if (!filters) {
        assert.equal(single.names[0], 'z')
        assert.deepStrictEqual(single.entries[0], ['x:z', { content: 'last\0', mode: '1006755' }])
      }
      const combined = await compare([tar(data, 'p'), tar(peer, 'p')], filters)
      if (!filters) {
        assert.deepStrictEqual(combined.entries[0], ['pz', { content: 'peer', mode: '100644' }])
      }
      await compare([tar(peer), tar(data, '')], filters)
      await compare([tar(data, 'b/'), tar(peer, 'a/'), tar(data, 'b/')], filters)
    }
  }
  const variants = direct - standard
  await compare([])
  const reject = async (input, diffFiles, code) => {
    await assert.rejects(read(input, { diffFiles }), error => {
      appendFileSync('untar.jsonl', JSON.stringify({ original: false, protection, code: error.code,
        message: error.message }) + '\n')
      assert.equal(error.code, code)
      return true
    })
    protection++
  }
  for (const raw of invalid) {
    await reject([tar(peer, 'a/'), tar(raw, 'b/')], [], 'EDIFFUNTAR')
  }
  for (const filters of ['x', [1], [null], ['x', {}]]) {
    await reject(tar(peer), filters, 'EAPIPROTOCOL')
  }
  console.log(JSON.stringify({ direct, standard, variants, protection }))
}
check().catch(err => { console.error(err); process.exitCode = 1 })
