'use strict'

const signals = require('./signals.js')
const { call } = require('../../arb-client.cjs')
const [exit, delay] = call('arb.signals', null)

const setup = fn => {
  const source = module.exports.process
  const subscribed = new Map()
  let active = false
  let last = null
  const unload = () => {
    if (!active) {
      return
    }
    for (const key of signals) {
      try {
        source.removeListener(key, subscribed.get(key))
      } catch {
        // Node may reject signal names that this OS does not implement.
      }
    }
    source.removeListener(exit, onBeforeExit)
    active = false
  }
  const onBeforeExit = () => {
    unload()
    source.kill(source.pid, last)
    setTimeout(() => {}, delay)
  }
  const listener = signal => () => {
    last = signal
    unload()
    if (call('arb.signals', ['relay', source.listeners(signal).length])) {
      source.once(exit, onBeforeExit)
    }
    fn({ signal })
  }
  for (const signal of signals) {
    const handler = listener(signal)
    subscribed.set(signal, handler)
    const max = source.getMaxListeners()
    let length
    try {
      length = source.listeners(signal).length
    } catch {
      continue
    }
    // EventEmitter also permits fractional or infinite limits. Convert
    // these by their comparison with this particular integer length.
    const bound = Number.isSafeInteger(max) && max >= 0 ? max : length >= max ? 0 : length + 1
    const limit = call('arb.signals', ['limit', length, bound])
    try {
      if (limit !== null) {
        source.setMaxListeners(limit)
      }
      source.on(signal, handler)
    } catch {
      // Best-effort registration, including unsupported signal aliases.
    }
  }
  active = true
  return unload
}

module.exports = Object.assign(fn => setup(fn), { process })
