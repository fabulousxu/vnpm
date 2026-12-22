'use strict'

const { log } = require('./log.cjs')
const input = {
  read: fn => new Promise((resolve, reject) => {
    if (!process.emit('input', 'read', resolve, reject, fn)) {
      resolve(fn())
    }
  }),
}
module.exports = { log, input }
