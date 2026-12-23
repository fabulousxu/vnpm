'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { virtual } = require('./arb-workspace-map.cjs')
const rules = call('arb.virtualEdges', null)

// Use the lock's actual dependency objects. Consumers of get('') can observe
// both deletions, including when a later workspace lookup throws.
const declarations = (lock, cwd, data) => {
  const prod = lock.dependencies || {}
  const dev = lock.devDependencies || {}
  const optional = lock.optionalDependencies || {}
  const peer = lock.peerDependencies || {}
  const peerOptional = {}
  if (lock.peerDependenciesMeta) {
    for (const [name, meta] of Object.entries(lock.peerDependenciesMeta)) {
      if (choose(rules.move, { optional: () => meta.optional, defined: () => peer[name] !== undefined })) {
        peerOptional[name] = peer[name]
        delete peer[name]
      }
    }
  }
  for (const key of Object.keys(optional)) {
    delete prod[key]
  }
  const workspace = {}
  for (const [name, path] of virtual({ cwd, lockfile: data() }).entries()) {
    workspace[name] = rules.workspace + path
  }
  return { prod, dev, optional, peer, peerOptional, workspace }
}

module.exports = (s, root, cwd) => {
  if (!choose(rules.inspect, { onDisk: () => s.loadedFromDisk, modern: () => !s.ancientLockfile })) {
    return false
  }
  const groups = declarations(s.get(''), cwd, () => s.data)
  const remaining = new Set(root.edgesOut.keys())
  for (const type of rules.order) {
    const deps = groups[type]
    for (const name in deps) {
      const edge = root.edgesOut.get(name)
      if (!choose(rules.agree, {
        found: () => edge,
        sameKind: () => edge.type === type,
        sameSpec: () => edge.spec === deps[name],
      })) {
        return true
      }
      remaining.delete(name)
    }
  }
  return remaining.size !== 0
}
