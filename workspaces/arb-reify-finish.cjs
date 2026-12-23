'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const relpath = require('./arborist/lib/relpath.js')
const calcDepFlags = require('./arborist/lib/calc-dep-flags.js')
const treeCheck = require('./arborist/lib/tree-check.js')
const { save } = require('./arb-reify-linked.cjs')
const runScript = require('./run-script.cjs')
const rules = call('arb.reifyFinish', null)
const trash = Symbol.for('trashList')

// Do not move a live actual node until both inventory scans have ended.
// A root assignment can immediately change both inventory iterators.
const reconcile = arb => {
  const { filterSet } = arb.diff
  const seen = new Set()
  const restore = new Set()
  for (const [loc, ideal] of arb.idealTree.inventory.entries()) {
    seen.add(loc)
    let actual, realpath
    const action = choose(rules.action, {
      selected: () => filterSet.has(ideal), present: () => (actual = arb.actualTree.inventory.get(loc)),
      linked: () => [...actual.linksIn].some(link => filterSet.has(link)),
      link: () => {
        realpath = actual.realpath
        return actual.isLink
      },
      idealLink: () => ideal.isLink, same: () => ideal.realpath === realpath,
    })
    if (action === 'detach') {
      ideal.root = null
    } else if (action === 'target') {
      seen.add(actual.location)
    } else if (action === 'restore') {
      restore.add(actual)
    }
  }
  for (const [loc, actual] of arb.actualTree.inventory.entries()) {
    if (!seen.has(loc)) {
      seen.add(loc)
      if (!filterSet.has(actual)) {
        restore.add(actual)
      }
    }
  }
  for (const node of restore) {
    node.root = arb.idealTree
  }
  for (const top of arb.idealTree.tops) {
    if (!top.linksIn.size) {
      top.root = null
    }
  }
  calcDepFlags(arb.idealTree)
}

const publish = (arb, linked) => {
  for (const node of arb.idealTree.inventory.values()) {
    if (node.inert) {
      node.parent = null
    }
  }
  for (const path of arb[trash]) {
    const node = arb.idealTree.inventory.get(relpath(arb.idealTree.realpath, path))
    if (choose(rules.remove, { present: () => node, owned: () => node.root === arb.idealTree })) {
      node.parent = null
    }
  }
  if (choose(rules.reconcile, {
    diff: () => arb.diff, filtered: () => arb.diff.filterSet.size, ordinary: () => !linked,
  })) {
    reconcile(arb)
  }
  if (!linked) {
    arb.idealTree.meta.filename = arb.idealTree.realpath + '/' + rules.file
    arb.idealTree.meta.hiddenLockfile = true
    arb.idealTree.meta.lockfileVersion = rules.version
  }
  arb.actualTree = arb.idealTree
  arb.idealTree = null
}

const scripts = async arb => {
  const { path, package: pkg } = arb.actualTree.target
  const stdio = choose(rules.stdio, { foreground: () => arb.options.foregroundScripts })
  const { scripts = {} } = pkg
  for (const event of rules.events) {
    if (Object.prototype.hasOwnProperty.call(scripts, event)) {
      process.emit('log', 'info', 'run', pkg._id, event, scripts[event])
      const name = rules.timer + event
      process.emit('time', 'start', name)
      const task = runScript({ event, path, pkg, stdio, scriptShell: arb.options.scriptShell })
      await task.finally(() => process.emit('time', 'end', name))
    }
  }
}

module.exports = async (arb, linked, isolatedTree) => {
  publish(arb, linked)
  if (choose(rules.cache, { local: () => !arb.options.global, write: () => !arb.options.dryRun })) {
    if (linked) {
      await save(arb, isolatedTree)
    } else {
      await arb.actualTree.meta.save()
    }
    const ignore = !!arb.options.ignoreScripts
    if (choose(rules.hooks, {
      write: () => !arb.options.dryRun, enabled: () => !ignore, diff: () => arb.diff,
      changed: () => arb.diff.children.length,
    })) {
      await scripts(arb)
    }
  }
  arb.auditReport = await arb.auditReport
  arb.finishTracker(rules.phase)
  process.emit('time', 'end', rules.phase)
  return treeCheck(arb.actualTree)
}
