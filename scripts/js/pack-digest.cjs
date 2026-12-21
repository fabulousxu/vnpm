'use strict'

const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { join } = require('node:path')
const fs = require('node:fs')
const { inspect } = require('node:util')
const ssri = require(join(process.argv[2], 'node_modules/ssri'))
const { verify } = require('../../workspaces/pack-digest.cjs')
const digest = (bytes, alg) => alg + '-' + createHash(alg).update(bytes).digest('base64')
const algorithms = ['md5', 'sha1', 'sha224', 'sha256', 'sha384', 'sha512']

const original = (bytes, claim, opts) => new Promise((resolve, reject) => {
  const integrity = claim && ssri.parse(claim)
  const stream = ssri.integrityStream({ ...opts, integrity })
  const parts = []
  stream.on('data', data => parts.push(data))
  stream.on('error', reject)
  stream.on('integrity', measured => {
    if (integrity) {
      integrity.merge(measured)
    }
    resolve({ metadata: String(integrity || measured), body: Buffer.concat(parts) })
  })
  stream.end(bytes)
})

const object = obj => {
  if (obj == null || typeof obj === 'number') {
    return obj
  }
  return { name: obj.constructor.name, fields: Object.keys(obj), text: String(obj),
    entries: Object.entries(obj).map(([algo, value]) => [algo,
      (Array.isArray(value) ? value : [value]).map(v => [v.constructor.name, { ...v }])]) }
}

const attempt = async (fn, data, claim, opts) => {
  let row
  try {
    const { metadata, body } = await fn(data, claim, opts)
    assert.deepStrictEqual(body, data)
    row = { metadata, data: body.toString('base64') }
  } catch (error) {
    if (error instanceof assert.AssertionError) {
      throw error
    }
    const { name, message, code, found, expected, algorithm, sri } = error
    if (algorithm) {
      assert.strictEqual(sri[algorithm], expected)
    }
    row = { name, message, code, fields: Object.keys(error), expected: object(expected),
      found: object(found), algorithm, sri: object(sri) }
  }
  fs.appendFileSync('digest.jsonl', JSON.stringify({ original: fn === original, row }) + '\n')
  return row
}
let direct = 0
let failed = 0
let protection = 0
const compare = async (data, claim, opts) => {
  const a = await attempt(original, data, claim, opts)
  const b = await attempt(verify, data, claim, opts)
  assert.deepStrictEqual(b, a, inspect({ direct, a, b, claim, opts }, { depth: 8, maxStringLength: 180 }))
  if (a.code) {
    assert(['EBADSIZE', 'EINTEGRITY'].includes(a.code))
    failed++
  }
  direct++
}
const main = async () => {
  for (const length of [0, 1, 512, 3073]) {
    const input = Buffer.alloc(length, Buffer.from([0, 255, 10, 13, 0]))
    for (const alg of algorithms) {
      const hash = digest(input, alg)
      const wrong = alg + '-xxx'
      const other = alg + '-yyy'
      for (const claim of [null, hash, hash + '?option', wrong, wrong + ' ' + other,
        wrong + ' ' + hash, hash + ' ' + wrong]) {
        for (const opts of [{}, { algorithms: ['sha256', 'sha512'] },
          { size: length }, { size: length + 1 }]) {
          await compare(input, claim, opts)
        }
      }
    }
    const sha512 = digest(input, 'sha512')
    const sha1 = digest(input, 'sha1')
    for (const claim of [sha512 + ' ' + sha1, sha1 + ' ' + sha512, 'sha1-wrong ' + sha512,
      sha1 + ' sha512-wrong']) {
      await compare(input, claim)
    }
  }
  for (const [claim, opts] of [[null, { algorithms: ['unknown'] }], ['bad-hash'], [''],
    ['123'], ['sha512-'], ['sha256']]) {
    const err = await attempt(verify, Buffer.alloc(1), claim, opts)
    assert.equal(err.code, claim === null ? 'ENOTSUP' : 'EINTEGRITY')
    protection++
  }
  console.log(JSON.stringify({ direct, failed, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
