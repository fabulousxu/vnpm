'use strict'

const { lstat } = require('node:fs/promises')
const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { registryResolved, isRegistryResolvedTarball } = require('./arborist/lib/registry-resolved.js')
const debug = require('./arborist/lib/debug.js')
const { link, validate } = require('./arb-reify-link.cjs')
const extract = require('./arb-reify-extract.cjs')
const { normalize } = require('./arb-manifest.cjs')
const patch = require('./arb-reify-patch.cjs')
const check = Symbol.for('checkBins')
const optional = Symbol.for('handleOptionalFailure')
const trash = Symbol.for('addNodeToTrashList')
const rules = call('arb.reifyNode', null)
const step = (...args) => call('arb.reifyNode', args)

// A physical parent can be the project because of hoisting. Only the
// declared edges (or their store snapshot) decide the source policy.
const root = node => node.isRootDependency || [...node.edgesIn].some(edge => choose(rules.root, {
  valid: () => edge.valid, root: () => edge.from?.isProjectRoot, workspace: () => edge.from?.isWorkspace,
}))

const inspect = async node => {
  let current
  try {
    current = await lstat(node.path)
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
  if (choose(rules.directory, {
    exists: () => current, nonDirectory: () => !current.isDirectory(),
  })) {
    debug.log(rules.debug, node)
    throw Object.assign(new Error(rules.message), { code: rules.code, path: node.path })
  }
}

const install = async (arb, state, node, deliver) => {
  await validate(arb, state, resolve(node.parent.path, 'node_modules'))
  if (node.isLink) {
    return link(arb, state, node)
  }

  let resolved = node.resolved
  const pick = choose(rules.select, {
    specified: () => node.resolved,
    resolved: () => (resolved = registryResolved(node.resolved, arb.options)),
    name: () => node.package.name, version: () => node.version,
  })
  if (pick === 'damaged') {
    process.emit('log', 'warn', rules.tracker, rules.warning)
    process.emit('log', 'verbose', rules.tracker, rules.unknown, node.path)
    node.parent = null
    node.fsParent = null
    arb[trash](node)
    return
  }
  const spec = pick === 'resolved'
    ? step('spec', `${node.name}`, `${resolved}`)
    : step('spec', `${node.package.name}`, `${node.version}`)
  await debug(() => inspect(node))
  const options = { ...arb.options, resolved, integrity: node.integrity, _isRoot: root(node) }
  const origin = choose(rules.registry, { registry: () => isRegistryResolvedTarball(node, arb.options) })
  if (origin === 'registry') {
    options.allowRemote = rules.allow
    options.replaceRegistryHost = rules.keep
  }
  await deliver(arb, spec, node.path, options)
  if (node.isInStore) {
    const { content } = await normalize(node.path)
    node.package.scripts = content.scripts
  }
  await patch(arb, node)
}

// Tracker creation is synchronous. Dispatch the work in a microtask so
// the optional handler sees the original node before a failure or detach.
module.exports = (arb, state, node, deliver = extract) => {
  const timer = step('timer', `${node.location}`)
  process.emit('time', 'start', timer)
  arb.addTracker(rules.tracker, node.name, node.location)
  const task = Promise.resolve().then(async () => {
    await arb[check](node)
    await install(arb, state, node, deliver)
    const { _id, deprecated } = node.package
    if (deprecated) {
      process.emit('log', 'warn', 'deprecated', step('deprecated', `${_id}`, `${deprecated}`))
    }
  })
  return arb[optional](node, task).then(() => {
    arb.finishTracker(rules.tracker, node.name, node.location)
    process.emit('time', 'end', timer)
    return node
  })
}
