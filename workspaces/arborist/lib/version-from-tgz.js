'use strict'

const { basename } = require('node:path')
const { URL } = require('node:url')
const { call: callSync } = require('../../arb-client.cjs')

module.exports = (name, tgz) => {
  const base = basename(tgz)
  const path = base.endsWith('.tgz') && /^https?:\//.test(tgz) ? new URL(tgz).pathname : null
  const key = typeof name === 'string' || name === null ? name : name !== undefined
  return callSync('arb.paths', ['version', key, base, path])
}
