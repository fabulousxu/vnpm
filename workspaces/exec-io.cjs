'use strict'

const { resolve, join } = require('node:path')
const root = resolve(require('./runtime-root.cjs'), 'lib/vnpm-exec')
require('./verify.cjs')(root, '4be911b094c12d41300a03603a127c867e8141e7fb168192ee655067f3539042')

module.exports = {
  onExit: require(join(root, 'node_modules/signal-exit')).onExit,
  read: require(join(root, 'node_modules/read')).read,
}
