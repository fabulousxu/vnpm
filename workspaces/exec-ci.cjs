'use strict'

const { callSync } = require('./bridge.cjs')
const present = callSync('exec.ciKeys', null).filter(key => process.env[key])
const isCI = callSync('exec.ci', [present, process.env.CI === 'false', process.env.NODE || ''])

module.exports = { isCI }
