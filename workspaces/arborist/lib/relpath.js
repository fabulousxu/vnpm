'use strict'

const { relative, resolve, win32 } = require('node:path')
const { call: callSync } = require('../../arb-client.cjs')

const relpath = (from, to) => {
  if (relative === win32.relative || typeof from !== 'string' || typeof to !== 'string') {
    return callSync('arb.paths', ['portable', relative(from, to)])
  }
  return callSync('arb.paths', ['relative', resolve(from), resolve(to)])
}

module.exports = relpath
