'use strict'

const t = require('tap')
const { getHeapStatistics } = require('node:v8')
const Cache = require('../vnpm-adapter/workspaces/arborist/lib/packument-cache.js')
const heap = Math.floor(getHeapStatistics().heap_size_limit)

t.test('weight boundaries and cache admission', t => {
  const cache = new Cache()
  const cap = Math.floor(heap / 8)
  t.equal(cache.maxSize, Math.floor(heap / 4))
  t.equal(cache.maxEntrySize, cap)
  for (const [length, estimate] of [[0, cap + 1], [undefined, cap + 1], [1, 2],
    [9999, 19998], [10000, 15000], [10001, 15001], [999999, 1499998], [1000000, cap + 1],
    [0.5, 1], ['20001', 30001], [-1, -2]]) {
    t.equal(cache.sizeCalculation({ _contentLength: length }), estimate)
  }
  const high = new Cache({ maxEntryFactor: 2 ** 44 })
  t.equal(high.sizeCalculation({}), high.maxEntrySize + 1)
  t.equal(cache.set('missing', {}), cache)
  t.equal(cache.has('missing'), false)
  t.end()
})

t.test('disposal and readmission use caller keys', t => {
  const cache = new Cache({ heapFactor: 128.5 / heap, maxEntryFactor: 1, sizeKey: 'bytes' })
  const value = { bytes: 60 }
  const events = []
  const log = (...args) => events.push(args)
  process.on('log', log)
  try {
    cache.set('a', value)
    cache.set('b', value)
    cache.set('a', value)
  } finally {
    process.off('log', log)
  }
  t.equal(cache.has('a'), true)
  t.equal(cache.get('a'), value)
  t.equal(cache.has('b'), false)
  t.equal(cache.calculatedSize, 120)
  t.strictSame(events, [
    ['silly', 'packumentCache', 'a', 'set', 'size:60 disposed:false'],
    ['silly', 'packumentCache', 'b', 'set', 'size:60 disposed:false'],
    ['silly', 'packumentCache', 'a', 'dispose'],
    ['silly', 'packumentCache', 'a', 'set', 'size:60 disposed:true'],
    ['silly', 'packumentCache', 'b', 'dispose'],
  ])
  t.end()
})
