'use strict'

const t = require('tap')
const { membership } = require('../vnpm-adapter/workspaces/membership.cjs')

t.test('membership overloads, slot kinds and request bodies', async t => {
  for (const value of [false, 1, null, [], { callee: true }, new Error(), () => {}, Symbol(), Object.create(null)]) {
    t.throws(() => membership('org.ls', [value, {}]), TypeError)
  }
  t.throws(() => membership('org.set', ['a', 'b', {}, { value: true }]), { code: 'EINVALIDTYPE' })
  const opts = { description: 'desc' }
  const role = membership('org.set', ['a', 'b', opts, {}])
  t.same(role.options.body, { user: 'b', role: undefined })
  t.equal(role.options.description, 'desc')
  const admin = membership('org.set', ['a', 'b', 'admin', {}])
  t.equal(admin.options.body.role, 'admin')
  t.equal(membership('org.rm', ['a', 'b', opts]).options.ignoreBody, true)
  t.equal(membership('team.create', ['a:b', opts]).options.body.description, 'desc')
  const lists = membership('team.lsUsers', ['a:b', {}])
  t.same(lists.options.query, { format: 'cli' })
  t.equal(lists.reply, 'items')
})
