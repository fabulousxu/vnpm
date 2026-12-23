'use strict'

const t = require('tap')
const nock = require('nock')
const { Readable } = require('node:stream')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')
const { collect, cutoff } = require('../vnpm-adapter/workspaces/pack-response.cjs')
const { request, read } = require('../vnpm-adapter/workspaces/packument.cjs')
const site = 'https://fixture.test'
const options = { registry: site + '/', retry: { retries: 0 } }
nock.disableNetConnect()

t.test('Node.querySelectorAll dispatches on the receiver and preserves the metadata cache', async t => {
  const root = new Node({ path: '/p', pkg: { name: 'sample-root', version: '1.0.0' } })
  const child = new Node({ name: 'sample', parent: root, pkg: { name: 'sample', version: '1.0.0' } })
  const server = nock(site)
  const seen = new Map()
  const opts = { ...options, packumentCache: seen }
  const body = JSON.stringify({ versions: { '1.2.3': {}, '1.0.0': {} } })
  server.get('/sample').reply(404, '{}')
  server.get('/sample').reply(200, body, { 'content-length': String(body.length) })
  for (let i = 0; i < 2; i++) {
    const found = await root.querySelectorAll(':outdated', opts)
    t.equal(found.length, 1)
    t.equal(found[0], child)
    t.equal([...seen.values()][0]._contentLength, body.length)
    t.strictSame(child.queryContext.versions, ['1.0.0', '1.2.3'])
  }
  t.equal((await child.querySelectorAll(':scope'))[0], child)
  server.post('/-/npm/v1/security/advisories/bulk').reply(200, {
    sample: [{ id: 'fixture', vulnerable_versions: '1' }],
  })
  t.equal((await child.querySelectorAll(':vuln', opts))[0], child)
  t.equal(child.queryContext.advisories[0].id, 'fixture')
  server.done()
})

t.test('metadata response and errors across both retry keys', async t => {
  const server = nock(site)
  const packumentCache = new Map()
  const opts = { ...options, packumentCache, userAgent: 'test' }
  for (const [full, status, count] of [[true, 404, 1], [false, 404, 2], [false, 403, 1]]) {
    server.get('/sample').times(count).reply(status, '{}')
    const ticket = await request({ name: 'sample', rawSpec: '*' }, { ...opts, fullMetadata: full }, false)
    await t.rejects(read(ticket, opts), { code: 'E' + status })
    t.equal(packumentCache.size, 0)
  }
  server.get('/sample').reply(200, '{')
  const ticket = await request({ name: 'sample', rawSpec: '*' }, options, false)
  await t.rejects(read(ticket, options), { type: 'invalid-json' })
  server.done()
  await t.rejects(collect(Readable.from([Buffer.from('123')]), 2), { code: 'EAPISIZE' })
  t.equal(cutoff({ before: new Date(0) }), '1970-01-01T00:00:00.000Z')
  t.equal(cutoff({ before: 'bad', npmCliConfig: [] }), '')
  t.throws(() => cutoff({ before: 'bad' }), TypeError)
})
