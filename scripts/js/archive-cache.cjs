'use strict'

const assert = require('node:assert/strict')
const { createHash } = require('node:crypto')
const { setImmediate: tick } = require('node:timers/promises')
const { appendFileSync, readdirSync } = require('node:fs')

// Keep a separate observation immediately on settlement. Pacote can
// resolve its promise before cacache finishes removing the Git clone.
// Drain outstanding asynchronous filesystem work on both sides before
// taking the complete tree (including tmp) for strict comparison.
const settled = async (tmp, log, original) => {
  const clones = readdirSync(tmp)
  appendFileSync(log, JSON.stringify({ original, tmp, clones }) + '\n')
  for (const name of clones) {
    assert(original)
    assert.match(name, /^git-clone[A-Za-z0-9]{6}$/)
  }
  const start = Date.now()
  do {
    await tick()
    assert(Date.now() - start < 10000)
  } while (process.getActiveResourcesInfo().some(r => r.startsWith('FSReq')))
  assert.deepStrictEqual(readdirSync(tmp), [])
}

const packageTimes = (files, start, end) => {
  for (const [name, record] of Object.entries(files)) {
    if (name.includes('/index-v5/') && record[1] !== null) {
      const [head, ...rows] = Buffer.from(record[1], 'base64').toString().split('\n')
      assert.equal(head, '')
      assert.ok(rows.length)
      record[1] = rows.map(row => {
        const [hash, data] = row.split('\t')
        assert.equal(row, hash + '\t' + data)
        assert.equal(createHash('sha1').update(data).digest('hex'), hash)
        const entry = JSON.parse(data)
        assert.equal(data, JSON.stringify(entry))
        assert(entry.key.startsWith('pacote:tarball:'))
        assert(Number.isSafeInteger(entry.time) && entry.time >= start && entry.time <= end)
        return data.replace('"time":' + entry.time, '"time":0')
      })
    }
  }
}

module.exports = { settled, packageTimes }
