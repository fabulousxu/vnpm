'use strict'

const { callSync } = require('../../bridge.cjs')
const { applyRequest } = require('../../request.cjs')
const { receive } = require('../../receive.cjs')

function search (query, opts) {
  return search.stream(query, opts).collect()
}

function searchStream (query, opts = {}) {
  const options = { ...opts.opts, ...opts }
  const text = Array.isArray(query) ? query.join(' ') : query
  const keys = ['limit', 'from', 'quality', 'popularity', 'maintenance'].filter(k => Object.hasOwn(options, k))
  const sort = typeof options.sortBy === 'string' ? options.sortBy : ''
  const plan = callSync('search.plan', [keys, sort, Boolean(options.detailed)])
  return receive(applyRequest(plan, [text, options]))
}

search.stream = searchStream
module.exports = search
