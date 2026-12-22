'use strict'

const { callSync } = require('../../bridge.cjs')

const parseAllowScriptsList = raw => {
  const inputs = Array.isArray(raw) ? raw : [raw]
  return callSync('config.list', inputs.filter(item => typeof item === 'string'))
}

module.exports = parseAllowScriptsList
