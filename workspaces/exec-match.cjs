'use strict'

const follow = require('./arb-decision.cjs')
const { atRoot } = require('./exec-actual.cjs')
const { homedir } = require('node:os')
const { callSync } = require('./exec-pure.cjs')

const request = (value, path = '.') => {
  const context = [process.cwd(), homedir(), path, value]
  const [raw, name, rawSpec, type, canonical, registry, local, cached] = callSync('exec.request', context)
  return { context, raw, name, rawSpec, type, canonical, registry, local, cached }
}

// The caller's inventory owns the name index. Interpret Lean's plan on
// the live iterator so an early hit also closes a generator on the host.
const text = value => typeof value === 'string' ? value : ''
const test = (kind, value, expected) => callSync('exec.test', [kind, text(value), text(expected)])

const missing = async (tree, spec, getManifest, cache = false, shallow = false) => {
  const [lookup, rule] = callSync('exec.scan', [spec.context, cache, shallow])
  const manifest = lookup === 'name' ? null : await getManifest(spec)
  if (lookup !== 'fresh') {
    const name = lookup === 'name' ? spec.name : manifest.name
    for (const node of tree.inventory.query('packageName', name)) {
      const hit = follow(rule, {
        top: () => atRoot(node),
        exact: () => node.pkgid === spec.raw,
        version: () => test('version', node.package.version, spec.rawSpec),
        resolved: () => test('source', node.package.resolved, manifest._resolved),
        realpath: () => test('source', node.realpath, manifest._resolved),
      })
      if (hit) {
        return { node }
      }
    }
  }
  return { manifest: lookup === 'name' ? await getManifest(spec) : manifest }
}

module.exports = { request, missing }
