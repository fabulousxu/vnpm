'use strict'

const { resolve, join } = require('node:path')
const root = resolve(require('./runtime-root.cjs'), 'lib/vnpm-config')
require('./verify.cjs')(root, 'b4f9797177caa506c2b4a8057aab7a8ce346317c658d1abbab915ef923cf077d')

module.exports = {
  nopt: require(join(root, 'node_modules/nopt')),
  ini: require(join(root, 'node_modules/ini')),
  events: require(join(root, 'node_modules/proc-log')),
  ci: require(join(root, 'node_modules/ci-info')),
}
