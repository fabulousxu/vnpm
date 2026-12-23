'use strict'

const { readdir } = require('node:fs/promises')
const { join, resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const step = (...args) => call('arb.actualPaths', args)
const { scope, installed } = call('arb.actualPaths', null)

const names = async (dir, direct) => {
  const entries = []
  for (const item of await readdir(dir)) {
    if (item.startsWith(scope)) {
      for (const child of await readdir(join(dir, item))) {
        entries.push(join(item, child))
      }
    } else {
      entries.push(item)
    }
  }
  return step('names', direct, entries)
}

// Callers pass resolved POSIX paths. The unbounded walk is used for
// cached filesystem parents, never for missing dependency searches.
const parents = (path, root = null) => step('parents', root, resolve(path))

module.exports = { names, parents, installed }
