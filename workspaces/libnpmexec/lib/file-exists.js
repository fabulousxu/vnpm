'use strict'

const { resolve } = require('node:path')
const { stat } = require('node:fs/promises')
const { call } = require('../../bridge.cjs')

const fileExists = async file => {
  try {
    return (await stat(file)).isFile()
  } catch {
    return false
  }
}

const localFileExists = async (dir, binName, root) => {
  const start = resolve(dir)
  if (typeof binName !== 'string') {
    resolve(start, binName)
  }
  const cutoff = typeof root === 'string' ? resolve(root).toLowerCase() : null
  const paths = await call('exec.paths', [start, binName, start.toLowerCase(), cutoff])
  for (const [directory, file] of paths) {
    if (await fileExists(file)) {
      return directory
    }
  }
  // Upstream resolves an invalid root only after the first candidate
  // missed. Let Node retain the exact exception for this argument.
  if (cutoff === null) {
    resolve(root)
  }
  return false
}

module.exports = { fileExists, localFileExists }
