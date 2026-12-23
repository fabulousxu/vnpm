'use strict'

const assert = require('node:assert/strict')
const { appendFileSync } = require('node:fs')
const { createHash } = require('node:crypto')
const { files } = require('./arb-tree.cjs')

const snapshot = path => files(path).map(([key, mode, nlink, , , data]) => [key, mode, nlink, data])

// Preserve each byte before comparing the cache. Only the insertion time
// within this invocation and the matching checksum depend on the clock.
const checkedFiles = (cache, original, index, start, checkKey) => {
  const stop = Date.now()
  const rows = snapshot(cache)
  appendFileSync('package-cache.jsonl', JSON.stringify({ original, index, start, stop, rows }) + '\n')
  for (const row of rows) {
    if (row[0].includes('/index-v5/') && row[3] !== null) {
      const [blank, ...lines] = Buffer.from(row[3], 'base64').toString().split('\n')
      assert.equal(blank, '')
      assert(lines.length)
      row[3] = lines.map(line => {
        const [checksum, raw] = line.split('\t')
        assert.equal(line, checksum + '\t' + raw)
        assert.equal(createHash('sha1').update(raw).digest('hex'), checksum)
        const item = JSON.parse(raw)
        assert.equal(raw, JSON.stringify(item))
        checkKey(item.key)
        assert(Number.isSafeInteger(item.time) && item.time >= start && item.time <= stop)
        item.time = 0
        return JSON.stringify(item)
      })
    }
  }
  return rows
}

const cacheFiles = (cache, original, index, start) =>
  checkedFiles(cache, original, index, start, key => assert(key.startsWith('pacote:tarball:')))

const reportFiles = (cache, original, index, start, expected) =>
  checkedFiles(cache, original, index, start, key => assert.equal(key, expected))

module.exports = { snapshot, cacheFiles, reportFiles }
