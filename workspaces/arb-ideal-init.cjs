'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { normalize } = require('./arb-manifest.cjs')
const { seed } = require('./arb-ideal-queue.cjs')
const realpath = require('./arborist/lib/realpath.js')
const Shrinkwrap = require('./arborist/lib/shrinkwrap.js')
const Node = require('./arborist/lib/node.js')
const Link = require('./arborist/lib/link.js')
const rules = call('arb.idealInit', null)
const all = Symbol.for('updateAll')
const names = Symbol.for('updateNames')

const fromPackage = async (arb, pkg) => {
  const real = await realpath(arb.path, arb[Symbol.for('realpathCache')], arb[Symbol.for('statCache')])
  const Kind = choose(rules.rootKind, { same: () => real === arb.path }) === 'node' ? Node : Link
  const params = path => ({
    path, realpath: real, pkg, extraneous: false, dev: false, devOptional: false,
    peer: false, optional: false, global: arb.options.global, installLinks: arb.installLinks,
    legacyPeerDeps: arb.legacyPeerDeps, loadOverrides: true,
  })
  const root = new Kind(params(arb.path))
  if (root.isLink) {
    root.target = new Node({ ...params(real), root })
  }
  return root
}

const lockOptions = arb => ({
  path: arb.path, lockfileVersion: arb.options.lockfileVersion, resolveOptions: arb.options,
})

const initial = async arb => {
  if (arb.options.global) {
    const root = await fromPackage(arb, { dependencies: {} })
    const meta = new Shrinkwrap(lockOptions(arb))
    meta.reset()
    root.meta = meta
    return root
  }
  try {
    const { content } = await normalize(arb.path)
    return await fromPackage(arb, content)
  } catch (error) {
    if (choose(rules.fatal, {
      json: () => error.code === 'EJSONPARSE', internal: () => String(error.code).startsWith('EAPI'),
    })) {
      throw error
    }
    return fromPackage(arb, {})
  }
}

const load = (arb, root) => {
  const action = choose(rules.source, {
    global: () => arb.options.global, disabled: () => !arb.options.usePackageLock, all: () => arb[all],
  })
  if (action === 'global') {
    return root
  }
  if (action === 'reset') {
    return Shrinkwrap.reset(lockOptions(arb)).then(meta => Object.assign(root, { meta }))
  }
  return arb.loadVirtual({ root })
}

const fill = async (arb, root) => {
  if (choose(rules.actual, {
    partial: () => !arb[all], local: () => !arb.options.global, absent: () => !root.meta.loadedFromDisk,
    global: () => arb.options.global, named: () => arb[names].length,
  })) {
    // This is a transplant into the fresh root. The caller's cached
    // actualTree must not be shared with the tree about to be mutated.
    await new arb.constructor(arb.options).loadActual({ root })
    if (root.target.children.size) {
      root.meta.loadedFromDisk = true
      const choice = choose(rules.version, { configured: () => arb.options.lockfileVersion })
      const version = choice === 'configured' ? arb.options.lockfileVersion : Shrinkwrap.defaultLockfileVersion
      root.meta.originalLockfileVersion = root.meta.lockfileVersion = version
    }
  }
  root.meta.inferFormattingOptions(root.package)
  return root
}

module.exports = async (arb, state) => {
  process.emit('time', 'start', rules.timer)
  const root = await initial(arb)
  return arb[Symbol.for('setWorkspaces')](root)
    .then(mapped => load(arb, mapped))
    .then(mapped => fill(arb, mapped))
    .then(tree => {
      seed(arb, state, tree)
      arb.idealTree = tree
      arb.virtualTree = null
      process.emit('time', 'end', rules.timer)
      return tree
    })
}
