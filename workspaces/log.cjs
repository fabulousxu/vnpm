'use strict'

const emit = level => (...args) => process.emit('log', level, ...args)
module.exports = { log: { notice: emit('notice'), warn: emit('warn'), verbose: emit('verbose') } }
