'use strict'

const { lstatSync } = require('node:fs')
const { rm } = require('node:fs/promises')
const { relative, resolve, toNamespacedPath } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { settle } = require('./arb-rebuild-set.cjs')
const { directoryAt, parent } = require('./arb-reify-path.cjs')
const globalBin = require('./arb-global-bin.cjs')
const { strict, failure } = require('./arb-reify-retire.cjs')
const retirePath = require('./arborist/lib/retire-path.js')
const rules = call('arb.reifySparse', null)
const trash = Symbol.for('trashList')
const rename = Symbol.for('renamePath')
const undo = Symbol.for('rollbackRetireShallowNodes')

const inspect = async (arb, state, path) => {
  let info
  try {
    info = await parent(path, false, entry => lstatSync(entry, { throwIfNoEntry: false }))
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
  if (choose(rules.obstacle, { exists: () => info, other: () => !info.isDirectory() })) {
    const retired = retirePath(path)
    await arb[rename](path, retired)
    // A failed move must not enroll an untouched file for recursive cleanup.
    state.retiredPaths[path] = retired
    state.retiredObstacles.set(retired, path)
    arb[trash].add(retired)
  }
}

const create = (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const leaves = arb.diff.leaves.filter(diff => choose(rules.leaf, {
    add: () => diff.action === rules.add, change: () => diff.action === rules.change,
    new: () => !state.sparseDirs.has(diff.ideal.path), ordinary: () => !diff.ideal.isLink,
  })).map(diff => diff.ideal)

  // Inspect parents first. Siblings share the promise, including a pending
  // retirement. Never look through a link that another leaf is replacing.
  const checked = new Map()
  const prepare = async node => {
    const path = resolve(node.path)
    call('arb.reifyPath', ['entry', relative(arb.path, path)])
    const root = resolve(node.top.path)
    const top = arb.options.global ? resolve(arb.path) : root
    const parts = arb.options.global
      ? call('arb.reifyGlobal', ['sparse', relative(top, root), relative(top, path)])
      : call('arb.reifySparse', ['path', relative(top, path)])
    await directoryAt(top, false, () => {})
    let current = top
    for (const part of parts) {
      current += '/' + part
      if (!checked.has(current)) {
        checked.set(current, inspect(arb, state, current))
      }
      await checked.get(current)
    }
    state.sparseDirs.add(node.path)
    // A later component can fail. Enroll the first new parent while its
    // descriptor is held, even when we never reach the final directory.
    await directoryAt(path, true, () => {}, made => state.sparseRoots.add(made))
  }
  return settle(leaves.map(prepare)).then(() => process.emit('time', 'end', rules.timer))
}

const rollback = async (arb, state, error) => {
  process.emit('time', 'start', rules.undo)
  const failures = []
  const discard = async path => {
    try {
      const bin = state.globalBins?.get(path)
      if (bin) {
        await globalBin.remove(arb, bin, path)
        return
      }
      if (!state.sparseRoots.has(path)) {
        call('arb.reifyPath', ['entry', relative(arb.path, path)])
      }
      await parent(path, false, entry => rm(entry, { recursive: true, force: true }))
    } catch (cause) {
      if (cause.code !== 'ENOENT') {
        failures.push([path, cause])
      }
    }
  }
  if (strict(error)) {
    for (const path of call('arb.reifySparse', ['links', [...state.createdLinks]])) {
      await discard(path)
    }
  }
  const targets = new Map()
  for (const path of [...state.sparseRoots, ...Object.keys(state.retiredPaths)]) {
    targets.set(toNamespacedPath(resolve(path)), path)
  }
  await settle([...targets.values()].map(discard))
  if (failures.length) {
    process.emit('log', 'warn', 'cleanup', rules.warning, failures)
  }
  process.emit('time', 'end', rules.undo)
  const report = choose(rules.cleanup, { strict: () => strict(error), failed: () => failures.length })
  return arb[undo](error, report ? failures.map(([p, cause]) => failure('remove', p, cause)) : [])
}

module.exports = { create, rollback }
