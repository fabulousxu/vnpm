'use strict'

const { parse } = require('../../arb-spec.cjs')
const matching = require('../../arb-query-match.cjs')
const query = require('../../arb-query-plan.cjs')
const updates = require('../../arb-query-updates.cjs')(async (name, options) => {
  const { request, read } = require('../../packument.cjs')
  const ticket = await request(parse(name), options, false)
  return read(ticket, options)
})
const notices = require('../../arb-query-notices.cjs')((path, options) =>
  require('../../registry.cjs').send(path, options))

module.exports = query(context => ({ ...matching, ...updates(context), ...notices(context) }))
