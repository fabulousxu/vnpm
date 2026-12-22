'use strict'

const types = require('./type-defs.js')

const describe = value => {
  if (Array.isArray(value)) {
    return value.map(describe)
  }
  const entry = Object.values(types).find(item => item.type === value)
  return entry?.description || value
}

module.exports = t => [].concat(describe(t)).filter(value => value !== undefined)
