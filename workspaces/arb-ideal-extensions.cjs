'use strict'

const choose = require('./arb-decision.cjs')
const { call } = require('./arb-client.cjs')
const NpmExtension = require('./arborist/lib/npm-extension.js')
const PackageExtensions = require('./arborist/lib/package-extensions.js')
const rules = call('arb.idealExtensions', null)

const refresh = (arb, state, before, extension, moduleLayer) => {
  if (!choose(rules.refresh, {
    disk: () => arb.idealTree.meta.loadedFromDisk, changed: () => before !== extension.hash,
  })) {
    return
  }
  // Detachment changes both inventory and adjacency. Snapshot the former
  // once per layer, and enumerate the incoming edges only at detachment.
  for (const node of [...arb.idealTree.inventory.values()]) {
    if (choose(rules.skip, {
      project: () => node.isProjectRoot, workspace: () => node.isWorkspace,
      top: () => node.isTop, module: () => moduleLayer, link: () => node.isLink,
    })) {
      continue
    }
    if (choose(rules.affected, {
      prior: () => moduleLayer ? node.npmExtensionApplied : node.packageExtensionsApplied,
      matches: () => moduleLayer
        ? extension.apply(node.package, { memoize: rules.memoize })
        : extension.wouldMatch(node.packageName, node.version),
    })) {
      for (const edge of node.edgesIn) {
        state.depsQueue.push(edge.from)
      }
      node.parent = null
    }
  }
}

const load = async (arb, state) => {
  const before = arb.idealTree.meta.npmExtensionHash
  if (arb.options.ignoreExtension) {
    return
  }
  const ext = new NpmExtension({ root: arb.idealTree.realpath, extensionFile: arb.options.extensionFile })
  state.npmExtension = ext
  arb.idealTree.meta.npmExtensionHash = ext.hash
  if (ext.present) {
    await ext.load()
  }
  refresh(arb, state, before, ext, true)
}

const compile = (arb, state) => {
  const pkg = arb.idealTree.target.package
  const before = arb.idealTree.meta.packageExtensionsHash
  const ext = new PackageExtensions(pkg.packageExtensions)
  state.packageExtensions = ext
  arb.idealTree.meta.packageExtensionsHash = ext.hash
  refresh(arb, state, before, ext, false)
}

const initialize = async (arb, state) => {
  for (const layer of rules.layers) {
    if (layer === 'npm') {
      await load(arb, state)
    } else {
      compile(arb, state)
    }
  }
}

const apply = (state, pkg) => {
  let npmExtensionApplied
  let packageExtensionsApplied
  for (const layer of rules.layers) {
    if (layer === 'npm') {
      const change = state.npmExtension?.apply(pkg)
      if (change) {
        pkg = change.pkg
        npmExtensionApplied = change.applied
      }
    } else if (state.packageExtensions?.present) {
      const change = state.packageExtensions.apply(pkg)
      if (change) {
        pkg = change.pkg
        packageExtensionsApplied = change.applied
      }
    }
  }
  return { pkg, npmExtensionApplied, packageExtensionsApplied }
}

module.exports = { initialize, apply }
