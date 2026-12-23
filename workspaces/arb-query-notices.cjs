'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const decide = (...args) => call('arb.queryNotices', args)
const { endpoint, method, gzip, send } = call('arb.queryNotices', null)
const scalar = value => [value === null ? 'null' : typeof value, typeof value === 'string' ? value : '']

const group = items => {
  const body = {}
  for (const node of items) {
    if (choose(send, {
      dependency: () => !node.isProjectRoot, public: () => !node.package.private,
      new: () => {
        if (!body[node.name]) {
          body[node.name] = []
        }
        return !body[node.name].includes(node.version)
      },
    })) {
      body[node.name].push(node.version)
    }
  }
  return body
}

// Keep the original records and their identity. Only the selector and
// scalar range inputs cross the bridge, including the kind of null.
const matches = (advisory, item, clauses) => {
  if (!decide('applies', ...scalar(advisory.vulnerable_versions), ...scalar(item.version))) {
    return false
  }
  return clauses.some(([levels, categories]) => {
    if (levels && !levels.includes(advisory.severity)) {
      return false
    }
    return categories === 'length' ? !!advisory.cwe.length
      : categories.every(key => advisory.cwe.includes(key))
  })
}

module.exports = read => context => ({
  async vuln (items, conditions) {
    if (!items.length) {
      return items
    }
    if (!context.notices) {
      const body = group(items)
      const { options } = context
      const response = await read(endpoint, {
        ...options, registry: options.auditRegistry || options.registry, method, gzip, body,
      })
      context.notices = await response.json()
    }
    const advisories = context.notices
    const clauses = decide('compile', conditions)
    return items.filter(item => {
      const found = advisories[item.name]?.filter(a => matches(a, item, clauses))
      if (found?.length) {
        item.queryContext = { advisories: found }
        return true
      }
      return false
    })
  },
})
