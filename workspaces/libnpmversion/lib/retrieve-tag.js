'use strict'

const git = require('../../git.cjs')
const { call } = require('../../bridge.cjs')

module.exports = async options => {
  const args = await call('version.inspect', 'describe')
  const result = await git.spawn(args, options)
  return call('version.coerce', result.stdout.trim())
}
