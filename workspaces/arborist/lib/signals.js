'use strict'

const { callSync } = require('../../bridge.cjs')
const platform = global.__ARBORIST_FAKE_PLATFORM__ || process.platform
module.exports = callSync('arb.signals', typeof platform === 'string' ? platform : '')
