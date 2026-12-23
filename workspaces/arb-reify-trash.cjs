'use strict'

const { relative } = require('node:path')
const { rm } = require('node:fs/promises')
const { call } = require('./arb-client.cjs')
const { parent } = require('./arb-reify-path.cjs')
const globalBin = require('./arb-global-bin.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.reifyTrash', null)
const trash = Symbol.for('trashList')

// Keep project paths in errors even though the actual operation uses
// the descriptor for the checked parent directory.
const remove = async (path, recursive) => {
  try {
    await parent(path, false, async file => {
      try {
        await rm(file, { recursive, force: true })
      } catch (error) {
        if (error.path) {
          error.path = error.path.replace(file, () => path)
          error.message = error.message.replace(file, () => path)
        }
        throw error
      }
    })
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
}

const empty = async (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const originals = new Map(Object.entries(state.retiredPaths).map(([from, to]) => [to, from]))
  const failures = []
  const tasks = []
  for (const path of arb[trash]) {
    const file = state.retiredObstacles?.get(path)
    const original = file || originals.get(path) || path
    tasks.push((async () => {
      try {
        const bin = state.globalBins?.get(path)
        if (bin) {
          await globalBin.remove(arb, bin, path)
          return
        }
        const args = [relative(arb.path, original), relative(arb.path, path)]
        const recursive = call('arb.reifyTrash', file ? ['obstacle', ...args] : args)
        await remove(path, recursive)
      } catch (error) {
        failures.push([path, error])
      }
    })())
  }
  await settle(tasks)
  if (choose(rules.warn, { failed: () => failures.length })) {
    process.emit('log', 'warn', rules.title, rules.message, failures)
  }
  process.emit('time', 'end', rules.timer)
}

module.exports = { empty, remove }
