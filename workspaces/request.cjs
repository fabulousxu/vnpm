'use strict'

const applyRequest = (plan, args) => {
  const opts = args[plan.options]
  const value = ([kind, key]) => {
    switch (kind) {
      case 'missing': return undefined
      case 'literal': return key
      case 'option': return opts[key]
      case 'argument': return args[key]
      default: throw new Error('Invalid request slot')
    }
  }
  const fields = list => Object.fromEntries(list.map(([key, slot]) => [key, value(slot)]))
  const options = { ...opts }
  if (plan.method !== null) {
    options.method = plan.method
  }
  if (plan.scope !== null) {
    options.scope = plan.scope
  }
  if (plan.query !== null) {
    options.query = Array.isArray(plan.query) ? fields(plan.query) : plan.query
  }
  if (plan.body.length) {
    options.body = fields(plan.body)
  }
  if (plan.reply === 'ignore') {
    options.ignoreBody = true
  }
  if (plan.spec !== null) {
    options.spec = plan.spec
  }
  return { path: plan.path, options, reply: plan.reply }
}

module.exports = { applyRequest }
