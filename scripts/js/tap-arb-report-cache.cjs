'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const storage = require('../vnpm-adapter/workspaces/arb-report-cache.cjs')

t.test('read the most recent cache row without treating its UTF-16 length as bytes', async t => {
  const cache = join(t.testdir(), 'records')
  const entry = { name: '@test/dep', id: 'a+/b==' }
  t.equal(storage.key(entry.name, entry.id), 'security-advisory:@test/dep:a+/b==')
  t.equal(await storage.get(cache, entry), null)
  t.notOk(fs.existsSync(cache))
  for (const title of ['v1', '依赖🍎', 'same', 'same']) {
    const data = JSON.stringify({ ...entry, title })
    t.equal(await storage.put(cache, entry, data), null)
    t.equal(await storage.get(cache, entry), data)
    t.equal(await storage.get(cache, { ...entry, id: 'other' }), null)
  }
})

t.test('the cache key is bound to the supplied object', async t => {
  const cache = join(t.testdir(), 'store')
  const entry = { name: 'p', id: '42' }
  await t.rejects(storage.put(cache, entry, '{"name":"q","id":"42"}'), { code: 'EAPIPROTOCOL' })
  t.notOk(fs.existsSync(cache))
})
