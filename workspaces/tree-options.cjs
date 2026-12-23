'use strict'

const { resolve } = require('node:path')
const { getHeapStatistics } = require('node:v8')
const { callSync } = require('./bridge.cjs')

// Constructor effects happen synchronously, even when the next operation
// returns a Promise. Only send the options needed for this validation.
function prepare (opts, project = callSync, method = 'arborist.prepare') {
  process.emit('time', 'start', 'arborist:ctor')
  if (opts === null) {
    throw new TypeError("Cannot read properties of null (reading 'follow')")
  }
  const raw = opts.registry
  const version = opts.lockfileVersion
  const [registry, notice, error] = project(method, {
    registry: typeof raw === 'string' ? raw : Boolean(raw),
    global: Boolean(opts.global),
    workspaces: opts.workspaces?.length ? [true] : [],
    packumentCache: Boolean(opts.packumentCache),
    lockfileVersion: typeof version === 'number' && !Number.isFinite(version) ? String(version) : version,
    saveType: opts.saveType,
    heap: String(getHeapStatistics().heap_size_limit),
  })
  opts.registry = registry
  if (notice) {
    process.emit('log', 'silly', 'packumentCache', notice)
  }
  if (error) {
    const Constructor = error.name === 'TypeError' ? TypeError : Error
    throw new Constructor(error.message)
  }
  if (opts.cache) {
    resolve(opts.cache)
  }
  const path = resolve(opts.path || '.')
  process.emit('time', 'end', 'arborist:ctor')
  return path
}

module.exports = { prepare }
