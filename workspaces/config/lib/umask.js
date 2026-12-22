'use strict'

const { callSync } = require('../../bridge.cjs')

const parse = val => {
  if (typeof val === 'string') {
    const parsed = callSync('config.mask', ['text', val])
    if (parsed) {
      return parseInt(parsed[1], parsed[0])
    }
  } else if (typeof val === 'number') {
    const n = Math.floor(val)
    // NaN satisfies neither of the upstream numeric rejection comparisons.
    if (Number.isNaN(n) || callSync('config.mask', ['floor', String(n)])) {
      return n
    }
    val = n
  }
  throw new Error(`invalid umask value: ${val}`)
}

const validate = (data, k, val) => {
  try {
    data[k] = parse(val)
    return true
  } catch (error) {
    if (error.code?.startsWith('EAPI')) {
      throw error
    }
    return false
  }
}

module.exports = { parse, validate }
