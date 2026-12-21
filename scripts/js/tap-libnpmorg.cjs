'use strict'

const t = require('tap')
const tnock = require('./fixtures/tnock.js')
const org = require('../vnpm-adapter/workspaces/libnpmorg')
const registry = 'https://mock.reg'

t.test('results have stable prototypes', async t => {
  const api = tnock(t, registry)
  const path = '/-/org/x/user'
  api.put(path).reply(200, 'null')
  api.put(path).reply(200, '{"__proto__":{"access":"secret"}}')
  api.get(path).reply(200, '{"__proto__":"member","test":"owner"}')
  const empty = await org.set('x', 'y', { registry })
  const detail = await org.set('x', 'y', 'owner', { registry })
  t.equal(empty.constructor.name, 'MembershipDetail')
  t.equal(Object.getPrototypeOf(detail), Object.getPrototypeOf(empty))
  t.equal(detail.access, undefined)
  t.same(Object.keys(detail), ['__proto__'])
  const roster = await org.ls('x', { registry })
  t.equal(roster.constructor.name, 'Roster')
  t.equal(roster.__proto__, 'member')
  t.equal(roster.test, 'owner')
})
