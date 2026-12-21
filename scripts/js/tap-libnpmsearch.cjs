'use strict'

const t = require('tap')
const tnock = require('./fixtures/tnock.js')
const search = require('../vnpm-adapter/workspaces/libnpmsearch')
const registry = 'https://search.test'
const url = '/-/v1/search?text=q&size=20&from=0&quality=0.65&popularity=0.98&maintenance=0.5'

t.test('missing package information and invalid dates', async t => {
  const mock = tnock(t, registry)
  mock.get(url).reply(200, { objects: [{ package: null }] })
  await t.rejects(search('q', { registry }), TypeError)
  mock.get(url).reply(200, { objects: [{ package: { date: 'bad' } }] })
  const [item] = await search('q', { registry, sortBy: ['quality'] })
  t.type(item.date, Date)
  t.ok(Number.isNaN(item.date.getTime()))
})

t.test('explicit undefined suppresses a default', async t => {
  const mock = tnock(t, registry)
  mock.get('/-/v1/search?text=q&from=3&quality=1&popularity=0&maintenance=0').reply(200, { objects: [] })
  t.same(await search(['q'], { registry, opts: { from: 3, limit: 1 }, limit: undefined, sortBy: 'quality' }), [])
})
