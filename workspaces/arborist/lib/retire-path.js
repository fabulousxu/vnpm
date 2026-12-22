'use strict'

const { dirname, basename, resolve } = require('node:path')
const { callSync } = require('../../bridge.cjs')

const retirePath = from =>
  callSync('arb.retire', [resolve(dirname(from)), basename(from), from])

module.exports = retirePath
