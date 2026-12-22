'use strict'

const { resolve } = require('../../arb-spec.cjs')
const { call } = require('../../arb-client.cjs')
const [program, fallback] = call('arb.lockSpec', null)

// Only bad package arguments and ordinary property access errors mean
// "try the version again". A failed transport must reach the caller.
const recover = error => {
  if (error?.code && !['EINVALIDTAGNAME', 'EINVALIDPACKAGENAME', 'ERR_INVALID_URL',
    'EUNSUPPORTEDPROTOCOL'].includes(error.code)) {
    throw error
  }
}

const test = (key, lock, current) => {
  if (key === 'registry') {
    return current.registry
  }
  if (key === 'git') {
    return current.type === 'git'
  }
  return lock[key]
}

module.exports = function specFromLock (name, lock, where) {
  const read = key => resolve(name, lock[key], where)
  let current
  let step = program
  try {
    while (step[0] !== 'retry') {
      const [op, key, yes, no] = step
      if (op === 'keep') {
        return current
      }
      if (op === 'read') {
        current = read(key)
        step = yes
      } else {
        step = test(key, lock, current) ? yes : no
      }
    }
  } catch (error) {
    recover(error)
  }
  try {
    return read(fallback)
  } catch (error) {
    recover(error)
    return {}
  }
}
