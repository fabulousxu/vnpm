'use strict'

const { call } = require('../../bridge.cjs')
const git = require('../../git.cjs')
const { log } = require('../../log.cjs')

module.exports = async options => {
  let state
  try {
    state = await git.isClean(options) ? 'clean' : 'dirty'
  } catch (error) {
    if (error.code !== 'ENOGIT') {
      throw error
    }
    state = 'missing'
  }
  const [permitted, warning] = await call('version.permission', [state, !!options.force])
  if (warning.length) {
    log.warn('version', ...warning)
  }
  return permitted
}
