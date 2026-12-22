'use strict'

const { callSync } = require('../../bridge.cjs')

class ErrInvalidAuth extends Error {
  constructor (problems) {
    const rows = problems.map(issue => {
      if (issue.action === 'delete') {
        return [`${issue.key}`, `${issue.where}`]
      }
      if (issue.action === 'rename') {
        return [`${issue.from}`, `${issue.to}`, `${issue.where}`]
      }
      return null
    })
    super(callSync('config.authError', rows))
    this.code = 'ERR_INVALID_AUTH'
    this.problems = problems
  }
}

module.exports = { ErrInvalidAuth }
