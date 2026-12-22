'use strict'

const { callSync } = require('../../exec-pure.cjs')

// Object identity and JS primitive equivalence are observed only here.
// Neither a package-supplied function nor a bin target is serialized.
const getBinFromManifest = mani => {
  const bin = mani.bin || {}
  const ids = new Map()
  const rows = Object.keys(bin).map(key => {
    const value = bin[key]
    if (!ids.has(value)) {
      ids.set(value, String(ids.size))
    }
    return [key, ids.get(value), !!value]
  })
  const alias = callSync('exec.bin', [rows, null])
  if (alias !== null) {
    return alias
  }
  const name = mani.name
  if (name === null || name === undefined) {
    throw new TypeError("Cannot read properties of " + name + " (reading 'replace')")
  }
  if (typeof name !== 'string') {
    throw new TypeError('mani.name.replace is not a function')
  }
  const chosen = callSync('exec.bin', [rows, name])
  if (chosen === null) {
    throw Object.assign(new Error('could not determine executable to run'), { pkgid: mani._id })
  }
  return chosen
}

module.exports = getBinFromManifest
