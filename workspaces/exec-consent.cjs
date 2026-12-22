'use strict'

const { call } = require('./bridge.cjs')
const { log, input } = require('./exec-log.cjs')
const { read } = require('./exec-reader.cjs')
const ci = require('./exec-ci.cjs')
const noTTY = require('./libnpmexec/lib/no-tty.js')

module.exports = async (add, yes) => {
  const explicit = yes == null ? null : yes === true
  const tty = !!add.length && explicit === null && !noTTY()
  const response = await call('exec.confirm', [add, explicit, tty, ci.isCI])
  if (response === null) {
    return
  }
  const [ask, message] = response
  if (!ask) {
    log.warn('exec', message)
    return
  }
  const answer = await input.read(() => read({ prompt: message, default: 'y' }))
  await call('exec.reply', answer)
}
