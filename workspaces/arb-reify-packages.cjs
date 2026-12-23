'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const onExit = require('./arborist/lib/signal-handling.js')
const rules = call('arb.reifyPackages', null)
const payloads = Symbol.for('bundledPayloadPaths')

module.exports = async (arb, state, report) => {
  state.createdLinks.clear()
  arb[payloads].clear()
  const mode = choose(rules.mode, { dry: () => arb.options.dryRun, only: () => arb.options.packageLockOnly })
  if (mode === 'skip') {
    return
  }
  if (mode === 'report') {
    return report()
  }
  let stopped
  const detach = onExit(({ signal }) => {
    detach()
    stopped = Object.assign(new Error(rules.message), { signal })
    return false
  })
  for (const [name, undo] of rules.steps) {
    try {
      await (name === rules.report ? report() : arb[Symbol.for(name)]())
      if (stopped) {
        throw stopped
      }
    } catch (error) {
      if (undo) {
        await arb[Symbol.for(undo)](error)
      }
      throw error
    }
  }
  detach()
}
