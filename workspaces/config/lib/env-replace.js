'use strict'

const { call: callSync } = require('../../config-client.cjs')
const { expand } = require('../../config-text.cjs')

module.exports = (f, env) => {
  if (f === null || f === undefined) {
    throw new TypeError("Cannot read properties of " + f + " (reading 'replace')")
  }
  if (f instanceof String) {
    f = f.valueOf()
  }
  if (typeof f !== 'string') {
    throw new TypeError('f.replace is not a function')
  }
  return f.includes('${') ? expand(callSync('config.replace', f), env) : f
}
