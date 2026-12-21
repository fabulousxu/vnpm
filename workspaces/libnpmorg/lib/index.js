'use strict'

const { membership } = require('../../membership.cjs')
const { receive } = require('../../receive.cjs')
const { put } = require('../../json-stream.cjs')

class MembershipDetail {}
class Roster {}

const assign = (record, entries) => {
  for (const [key, value] of entries) {
    put(record, key, value)
  }
  return record
}

const org = module.exports
org.set = (name, user, role, opts = {}) =>
  receive(membership('org.set', [name, user, role, opts]))
    .then(data => assign(new MembershipDetail(), Object.entries(data ?? {})))

org.rm = (name, user, opts = {}) =>
  receive(membership('org.rm', [name, user, opts])).then(() => null)

org.ls = (name, opts = {}) =>
  org.ls.stream(name, opts).collect().then(entries => assign(new Roster(), entries))

org.ls.stream = (name, opts = {}) => receive(membership('org.ls', [name, opts]))
