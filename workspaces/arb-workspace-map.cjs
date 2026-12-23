'use strict'

const { join } = require('node:path')
const { call } = require('./arb-client.cjs')
const { minimatch } = require('./provider.cjs')
const { folderName } = require('./arb-lock-meta.cjs')
const step = (...args) => call('arb.workspaceMap', args)
const rules = call('arb.workspaceMap', null)

const patterns = (declared = []) => {
  const raw = Array.isArray(declared.packages) ? declared.packages : declared
  if (!Array.isArray(raw)) {
    throw Object.assign(new TypeError(rules.invalid), { code: 'EWORKSPACESCONFIG' })
  }
  const [ok, rows] = step('patterns', raw)
  if (!ok) {
    throw new TypeError(rows)
  }
  const positive = []
  let negative = []
  for (const [negated, pattern] of rows) {
    if (negated) {
      negative.push(pattern)
    } else {
      if (negative.length) {
        negative = step('include', negative.map(key => [key, minimatch(pattern, key)]))
      }
      positive.push(pattern)
    }
  }
  const kept = step('order', [positive], negative.flatMap(p => minimatch.match(positive, p)))
  return { positive: kept, negative }
}

// Keep package objects on the host. Only pattern strings and matched
// keys enter the ordering step, including duplicate matches.
const virtual = (opts = {}) => {
  if (!opts?.lockfile) {
    throw Object.assign(new TypeError(rules.absent), { code: 'EMAPWORKSPACESLOCKFILE' })
  }
  if (!opts.cwd) {
    opts.cwd = process.cwd()
  }
  const { packages = {} } = opts.lockfile
  const { positive, negative } = patterns((packages[''] || {}).workspaces)
  const byPath = new Map()
  if (positive.length || negative.length) {
    const keys = Object.keys(packages)
    const blocked = [...negative, rules.installed].flatMap(pattern => minimatch.match(keys, pattern))
    const groups = positive.map(pattern => minimatch.match(keys, pattern))
    for (const key of step('order', groups, blocked)) {
      const dir = join(opts.cwd, key)
      byPath.set(dir, packages[key].name || folderName(dir))
    }
  }
  const results = new Map()
  for (const [dir, name] of byPath) {
    results.set(name, dir)
  }
  return results
}

module.exports = { patterns, virtual }
