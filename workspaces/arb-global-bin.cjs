'use strict'

const { lstatSync, readlinkSync } = require('node:fs')
const { rename, unlink } = require('node:fs/promises')
const { basename, dirname, relative, resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const { parent } = require('./arb-reify-path.cjs')
const deny = () => problem('EUNSAFEPATH', 'Expected a package-owned global link')
const inspect = path => lstatSync(path, { throwIfNoEntry: false })

// Both names come from the same internal retirement, not from arbitrary
// move arguments. Limit every operation to this pair and one open parent.
const register = (arb, state, dir, original, retired) => {
  if (resolve(original) !== original) {
    throw deny()
  }
  const owner = relative(arb.path, dir)
  call('arb.globalBin', ['register', owner, relative(dirname(arb.path), original)])
  const entry = { owner, original, retired }
  state.globalBins.set(original, entry)
  if (retired) {
    state.globalBins.set(retired, entry)
  }
}

const owned = (arb, entry, path) => {
  const current = inspect(path)
  if (!current) {
    return false
  }
  if (!current.isSymbolicLink()) {
    throw deny()
  }
  const target = resolve(dirname(entry.original), readlinkSync(path))
  call('arb.globalBin', ['target', entry.owner, relative(arb.path, target)])
  return true
}

const move = async (arb, entry, from, to) => {
  const match = (from === entry.original && to === entry.retired) ||
    (from === entry.retired && to === entry.original)
  if (!entry.retired || !match || dirname(from) !== dirname(to)) {
    throw deny()
  }
  return parent(from, true, async source => {
    if (!owned(arb, entry, source)) {
      return null
    }
    const destination = resolve(dirname(source), basename(to))
    if (inspect(destination)) {
      throw deny()
    }
    await rename(source, destination)
  })
}

const remove = async (arb, entry, path) => {
  try {
    await parent(path, false, async key => {
      if (owned(arb, entry, key)) {
        await unlink(key)
      }
    })
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
}

module.exports = { register, move, remove }
