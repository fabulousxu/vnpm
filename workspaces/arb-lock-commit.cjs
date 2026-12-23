'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { log } = require('./log.cjs')
const legacy = require('./arb-legacy-write.cjs')
const relpath = require('./arborist/lib/relpath.js')

const rules = call('arb.lockCommit', null)
const decide = (...args) => call('arb.lockCommit', args)

const rebuild = (s, metadata) => {
  if (s.yarnLock) {
    s.yarnLock.fromTree(s.tree)
  }
  const root = metadata(s.tree.target, s.path, s.resolveOptions)
  for (const field of rules.hashes) {
    if (s[field]) {
      root[field] = s[field]
    }
  }
  s.data.packages = {}
  if (Object.keys(root).length) {
    s.data.packages[''] = root
  }
  for (const node of s.tree.root.inventory.values()) {
    if (!choose(rules.include, {
      tree: () => node === s.tree, root: () => node.isRoot, empty: () => node.location === '',
    })) {
      continue
    }
    const loc = relpath(s.path, node.path)
    if (choose(rules.stale, {
      extra: () => node.extraneous,
      dependency: () => decide('dependency', loc),
      parent: () => node.fsParent, parentRoot: () => node.fsParent.isRoot,
    })) {
      continue
    }
    const meta = metadata(node, s.path, s.resolveOptions)
    if (!choose(rules.inert, { inert: () => node.inert, version: () => node.package.version })) {
      s.data.packages[loc] = meta
    }
  }
}

const upgrade = s => {
  const read = {
    hidden: () => s.hiddenLockfile,
    patched: () => Object.values(s.data.packages).some(p => p.patched),
    extended: () => s.packageExtensionsHash || s.npmExtensionHash ||
      Object.values(s.data.packages).some(p => p.packageExtensionsApplied || p.npmExtensionApplied),
    old: () => s.lockfileVersion < rules.upgradeVersion,
  }
  for (const key of ['patch', 'extension']) {
    if (choose(rules[key], read)) {
      log.warn('shrinkwrap', decide('upgrade', key === 'patch', String(s.lockfileVersion)))
      s.lockfileVersion = rules.upgradeVersion
    }
  }
}

const project = s => {
  upgrade(s)
  s.data.lockfileVersion = s.lockfileVersion
  const action = choose(rules.finalize, {
    hidden: () => s.hiddenLockfile,
    tree: () => s.tree,
    throughThree: () => s.lockfileVersion <= 3,
  })
  if (action === 'hidden') {
    delete s.data.packages['']
    delete s.data.dependencies
  } else if (action === 'write') {
    legacy(s, s.tree, s.data)
  }
  const field = choose(rules.project, {
    modern: () => s.lockfileVersion >= 3, legacy: () => s.lockfileVersion < 2,
  })
  if (field) {
    const { [field]: ignored, ...out } = s.data
    return out
  }
  return { ...s.data }
}

module.exports = { rebuild, project }
