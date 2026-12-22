'use strict'

const { resolve } = require('node:path')
const { callSync } = require('./bridge.cjs')
const { expand } = require('./config-text.cjs')
const types = require('./config/lib/type-defs.js')
const umask = require('./config/lib/umask.js')

const flags = (definition, element, platform) => {
  const members = new Set([].concat(definition))
  return [members.has(types.path.type), members.has(Boolean), members.has(String),
    members.has(types.Umask.type), members.has(Number), members.has(Date),
    !element && members.has(Array), platform === 'win32']
}

const plan = rows => callSync('config.fields', rows)

const convert = ([mode, parts, path], env, home, list) => {
  switch (mode) {
    case 'list': return list(parts)
    case 'undefined': return undefined
    case 'literal': return parts
  }
  let value = expand(parts, env)
  if (mode === 'date') {
    return new Date(value)
  }
  if (path) {
    const user = value.startsWith('~/') || (path === 'win32' && value.startsWith('~\\'))
    value = user && home ? resolve(home, value.slice(2)) : resolve(value)
  }
  if (mode === 'mask') {
    try {
      return umask.parse(value)
    } catch (error) {
      if (error.code?.startsWith('EAPI')) {
        throw error
      }
      // Validation receives the invalid text and issues the warning.
      return value
    }
  }
  return mode === 'number' && !isNaN(value) ? +value : value
}

module.exports = { flags, plan, convert }
