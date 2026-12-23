'use strict'

const { relative, dirname } = require('node:path')
const { call } = require('./arb-client.cjs')
const { log } = require('./log.cjs')
const { observe, publish } = require('./document.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.lockSave', null)

const write = async (file, data, hidden) => {
  try {
    if (hidden) {
      const dir = await observe(dirname(file))
      if (dir) {
        call('arb.lockSave', ['directory', dir.isDirectory()])
      }
    }
    const info = await observe(file)
    const create = call('arb.lockSave', ['target', info && [info.isFile(), info.nlink === 1n]])
    await publish(file, info, create, data)
  } catch (error) {
    // An absent optional destination is benign. Never recursively remove
    // an object we failed to update, or hide a transport failure.
    if (!choose(rules.missing, { hidden: () => hidden, absent: () => error.code === 'ENOENT' })) {
      throw error
    }
  }
}

const saveYarn = state => {
  let value, size
  const action = choose(rules.yarn, {
    present: () => (value = state.yarnLock),
    nonempty: () => (size = state.yarnLock.entries.size),
  })
  return action === 'write' ? write(state.path + '/yarn.lock', state.yarnLock.toString(), false)
    : action === 'size' ? size : value
}

module.exports = (state, options) => {
  if (!state.data) {
    throw new Error(rules.unloaded)
  }
  const json = state.toString(options)
  if (choose(rules.warn, {
    hidden: () => state.hiddenLockfile,
    original: () => state.originalLockfileVersion !== undefined,
    different: () => state.originalLockfileVersion !== state.lockfileVersion,
  })) {
    log.warn('shrinkwrap', call('arb.lockCommit', ['conversion', relative(process.cwd(), state.filename),
      String(state.originalLockfileVersion), String(state.lockfileVersion)]))
  }
  return Promise.all([write(state.filename, json, state.hiddenLockfile), saveYarn(state)])
}
