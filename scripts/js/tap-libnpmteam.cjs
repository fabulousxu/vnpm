'use strict'

const t = require('tap')
const tnock = require('./fixtures/tnock.js')
const team = require('../vnpm-adapter/workspaces/libnpmteam')
const registry = 'https://mock.reg'

t.test('validation timing and streams', async t => {
  t.throws(() => team.edit(), /edit is not implemented/)
  t.throws(() => team.add('a', 'bad'), { code: 'EINVALIDTYPE' })
  await t.rejects(team.rm('a', 'bad'), { code: 'EINVALIDTYPE' })
  await t.rejects(team.destroy('a'), { code: 'EINVALIDTYPE' })
  await t.rejects(team.create(null), TypeError)
  const mock = tnock(t, registry)
  mock.get('/-/org/a/team?format=cli').reply(403, { error: 'no access' })
  await t.rejects(team.lsTeams('a', { registry }), { code: 'E403' })
  mock.get('/-/team/a/b/user?format=cli').reply(200, ['one', 'two'])
  const results = await team.lsUsers('a:b', { registry, mapJSON: value => value.length })
  t.same(results, [3, 3])
})
