'use strict'

const { dirname } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { collect } = require('./arb-rebuild-set.cjs')
const { strict } = require('./arb-rebuild-scope.cjs')
const { isScriptAllowed, trustedDisplay, getPolicySourceKey } = require('./arborist/lib/script-allowed.js')
const { strictAllowScriptsError } = require('./arborist/lib/unreviewed-scripts.js')
const rules = call('arb.rebuildQueue', null)
const removed = Symbol.for('trashList')
const recorded = Symbol.for('bundledPayloadPaths')

const payload = (arb, node) => {
  if (node.inBundle) {
    return true
  }
  const paths = arb[recorded]
  if (!paths.size) {
    return false
  }
  let path = node.path
  while (!paths.has(path)) {
    const parent = dirname(path)
    if (parent === path) {
      return false
    }
    path = parent
  }
  return true
}

const owner = (arb, node) => {
  const target = node.target
  return choose(rules.owner, {
    project: () => node.isProjectRoot, rootTarget: () => target.isProjectRoot, self: () => target === target.root,
    workspace: () => node.isWorkspace, targetWorkspace: () => target.isWorkspace,
    managed: () => target.isOwnerWorkspace, listed: () => arb.options.allowScriptsOwnerPaths?.includes(target.realpath),
  })
}

// The policy used for review can differ from the one used for queueing.
// Only the latter decides whether an event is actually scheduled.
const review = (arb, nodes, type) => {
  const policy = arb.options.strictAllowScriptsPolicy ?? arb.options.allowScripts
  const pending = []
  const sources = new Set()
  for (const node of nodes) {
    const target = node.target
    if (choose(rules.skip, {
      owner: () => owner(arb, node), trash: () => arb[removed].has(target.path),
      link: () => node.isLink, store: () => target.isInStore, payload: () => payload(arb, target),
    })) {
      continue
    }
    const scripts = target.package.scripts || {}
    const events = rules[type].filter(key => scripts[key])
    const runnable = Object.fromEntries(events.map(key => [key, scripts[key]]))
    if (!events.length || isScriptAllowed(target, policy) !== null) {
      continue
    }
    const display = trustedDisplay(target)
    const key = getPolicySourceKey(target)
    if (key) {
      sources.add(`  ${display.name || target.location}: ${key}`)
    }
    pending.push({ node: { name: display.name || target.location, package: display }, scripts: runnable })
  }
  if (pending.length) {
    const remediation = call('arb.rebuildQueue', ['help', [...sources]])
    throw strictAllowScriptsError(pending, { remediation })
  }
}

const queue = async (arb, state, nodes, type) => {
  process.emit('time', 'start', rules.timer)
  const sorted = await collect(arb, state, nodes)
  if (strict(arb)) {
    review(arb, sorted, type)
  }
  for (const node of sorted) {
    const { bin, scripts = {} } = node.target.package
    const { preinstall, install, postinstall, prepare } = scripts
    const allowed = choose(rules.allowed, {
      all: () => arb.options.dangerouslyAllowAllScripts,
      payload: () => payload(arb, node.target), workspace: () => node.isWorkspace,
      approved: () => isScriptAllowed(node.target, arb.options.allowScripts) === true,
    })
    for (const [key, value] of Object.entries({ bin, preinstall, install, postinstall, prepare })) {
      if (choose(rules.enqueue, { present: () => value, bin: () => key === 'bin', allowed: () => allowed })) {
        state.queues[key].push(node)
      }
    }
  }
  process.emit('time', 'end', rules.timer)
}

module.exports = { collect, review, queue }
