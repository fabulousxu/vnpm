'use strict'

const { callSync } = require('./bridge.cjs')
const { nopt } = require('./config-io.cjs')
const { checkLayer, requireLayer, valid } = require('./config-store.cjs')
const typeDefs = require('./config/lib/type-defs.js')
const scope = require('./config/lib/nerf-dart.js')
const schema = callSync('config.auth', null)
const moves = callSync('config.moves', null)

class ErrInvalidAuth extends Error {
  constructor (problems, message) {
    super(message)
    this.code = 'ERR_INVALID_AUTH'
    this.problems = problems
  }
}

const current = config => {
  for (const [name, item] of config.data) {
    if (item.valid === false || (item.valid === null && !config.validate(name))) {
      return false
    }
  }
  return true
}

const check = (config, where) => {
  const item = config.data.get(where)
  item[valid] = true
  nopt.lib.clean(item.data, {
    types: config.types,
    typeDefs,
    invalidHandler: (key, value, type) =>
      config.invalidHandler(key, value, type, item.source, where),
  })
  return item[valid]
}

// Preserve access order, including the read that can throw before load
// completes. Classification needs no credential or filesystem values.
const project = (config, where) => {
  const flags = []
  let prefix
  for (const [key, peer, obsolete] of schema) {
    if (!obsolete && prefix === undefined) {
      prefix = scope(config.get('registry'))
    }
    const found = !!config.get(key, where)
    flags.push([found, !found || !peer || !!config.get(peer, where)])
  }
  return [where, prefix, flags]
}

const validate = (config, where) => {
  if (where) {
    return check(config, where)
  }
  const inputs = []
  let result = true
  for (const key of config.data.keys()) {
    if (checkLayer(key)) {
      const ok = config.validate(key)
      result = result && ok
      if (requireLayer(key).mode !== null) {
        inputs.push(project(config, key))
      }
    }
  }
  const issue = callSync('config.auth', inputs)
  if (issue) {
    throw new ErrInvalidAuth(issue[1], issue[0])
  }
  return result
}

const repair = (config, problems) => {
  if (!problems) {
    try {
      config.validate()
      return
    } catch (err) {
      if (err.code !== 'ERR_INVALID_AUTH') {
        throw err
      }
      problems = err.problems
    }
  }
  for (const problem of problems) {
    if (problem.action === 'delete') {
      config.delete(problem.key, problem.where)
    } else if (problem.action === 'rename') {
      const { where, from, to } = problem
      const taken = config.find(to) !== null
      const raw = !taken && config.data.get(where).raw?.[from]
      const move = moves[Number(!taken)][Number(!raw)]
      if (move !== 'remove') {
        const value = config.get(from, where)
        config.set(to, move === 'raw' ? raw : value, where)
      }
      config.delete(from, where)
    }
  }
}

module.exports = { current, validate, repair }
