'use strict'

const { homedir } = require('node:os')
const { callSync } = require('./exec-pure.cjs')

const request = (value, path = '.') => {
  const context = [process.cwd(), homedir(), path, value]
  const [raw, name, rawSpec, type, canonical, registry, local, cached] = callSync('exec.request', context)
  return { context, raw, name, rawSpec, type, canonical, registry, local, cached }
}

const row = n => [n.packageName || '', n.package.version || '', n.pkgid, n.isTop ?? (n.depth === 0),
  n.package.resolved || '', n.realpath]

const find = (tree, spec, cache, shallow, manifest) => {
  const name = manifest ? manifest.name : spec.name
  const nodes = Array.from(tree.inventory.query('packageName', name))
  const meta = manifest && { name, _resolved: manifest._resolved }
  const hit = callSync('exec.find', [spec.context, cache, shallow, meta, nodes.map(row)])
  return hit === null ? null : nodes[hit]
}

const missing = async (tree, spec, getManifest, cache = false, shallow = false) => {
  if (cache ? spec.cached : spec.local) {
    const node = find(tree, spec, cache, shallow)
    return node ? { node } : { manifest: await getManifest(spec) }
  }
  const manifest = await getManifest(spec)
  if (!cache && spec.type === 'directory') {
    return { manifest }
  }
  const node = find(tree, spec, cache, shallow, manifest)
  return node ? { node } : { manifest }
}

module.exports = { request, missing }
