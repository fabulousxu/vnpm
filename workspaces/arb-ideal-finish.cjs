'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { log } = require('./log.cjs')
const { check } = require('./arb-ideal-checks.cjs')
const { resolvePatchedDependencies } = require('./arborist/lib/patched-dependencies.js')
const { hasExtensionFile } = require('./arborist/lib/npm-extension.js')
const rules = call('arb.idealFinish', null)

const warn = (...args) => log.warn(...call('arb.idealFinish', args))
const selected = (rule, node) => choose(rule, {
  workspace: () => node.isWorkspace, target: () => !node.isLink,
  nonroot: () => !node.isProjectRoot, file: () => hasExtensionFile(node.realpath),
})

const packageNotes = (arb, table) => {
  if (table?.present) {
    for (const node of arb.idealTree.inventory.values()) {
      if (selected(rules.member, node)) {
        if (node.package.packageExtensions !== undefined) {
          warn('package', `${node.name}`)
        }
        if (table.wouldMatch(node.name, node.version)) {
          warn('selector', `${node.name}`, `${node.version}`)
        }
      }
    }
  }
}

const moduleNotes = arb => {
  for (const node of arb.idealTree.inventory.values()) {
    if (selected(rules.localFile, node)) {
      warn('module', `${node.name}`)
    }
  }
}

module.exports = async (arb, state, options) => {
  for (const step of rules.steps) {
    switch (step) {
      case 'check': await check(arb); break
      case 'patches':
        await resolvePatchedDependencies(arb.idealTree, {
          path: arb.path, allowUnusedPatches: arb.options.allowUnusedPatches, rm: options.rm || [],
        })
        break
      case 'package': packageNotes(arb, state.packageExtensions); break
      case 'module': moduleNotes(arb); break
    }
  }
}
