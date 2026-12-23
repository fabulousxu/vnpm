'use strict'

const { resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { installed } = require('./arb-actual-paths.cjs')
const { change } = require('./arb-node-slots.cjs')
const Link = require('./arborist/lib/link.js')
const NpmExtension = require('./arborist/lib/npm-extension.js')
const PackageExtensions = require('./arborist/lib/package-extensions.js')

const rules = call('arb.actual', null)

// The workspace map uses original paths. Targets reached through symlinks
// may instead be indexed by their resolved paths on the node.
const synthesize = (root, options) => {
  if (!choose(rules.link, {
    linked: () => options.installStrategy === rules.strategy, mapped: () => root.workspaces,
  })) {
    return
  }
  const pkg = root.package
  const declared = new Set(Object.keys(Object.assign({}, ...rules.fields.map(key => pkg[key]))))
  const targets = new Map()
  for (const target of root.fsChildren) {
    targets.set(target.path, target)
    targets.set(target.realpath, target)
  }
  for (const [name, location] of root.workspaces.entries()) {
    if (choose(rules.synthesize, {
      undeclared: () => !declared.has(name), missing: () => !root.children.has(name),
    })) {
      const target = targets.get(location)
      if (target) {
        new Link({ name, path: resolve(root.path, installed, name), realpath: target.realpath,
          target, parent: root, root })
      }
    }
  }
}

const apply = (tree, extension, field) => {
  for (const node of tree.inventory.values()) {
    if (choose(rules.install, {
      ordinary: () => !node.isLink, dependency: () => !node.isProjectRoot,
      named: () => node.name, installed: () => node.inNodeModules(),
    })) {
      const result = extension.apply(node.package)
      if (result) {
        node.package = result.pkg
        node[field] = result.applied
      }
    }
  }
  // Visit a second time so link order cannot affect provenance.
  for (const node of tree.inventory.values()) {
    if (choose(rules.mirror, { link: () => node.isLink, provenance: () => node.target?.[field] })) {
      node[field] = node.target[field]
    }
  }
}

const transform = async (tree, options) => {
  if (!options.ignoreExtension) {
    const ext = new NpmExtension({ root: tree.realpath, extensionFile: options.extensionFile })
    if (ext.present) {
      await ext.load()
      apply(tree, ext, 'npmExtensionApplied')
    }
  }
}

const extend = tree => {
  const ext = new PackageExtensions(tree.target?.package?.packageExtensions)
  if (ext.present && ext.selectors.length) {
    apply(tree, ext, 'packageExtensionsApplied')
  }
}

const reapply = tree => {
  if (tree.overrides) {
    for (const node of tree.inventory.values()) {
      if (choose(rules.reapply, { link: () => node.isLink, overrides: () => node.overrides })) {
        node.recalculateOutEdgesOverrides()
      }
    }
  }
}

const transplant = (tree, root, keep) => {
  if (!choose(rules.transplant, { provided: () => root, different: () => root !== tree })) {
    return tree
  }
  tree[change](root.path)
  for (const child of tree.children.values()) {
    if (!keep(child)) {
      child.root = null
    }
  }
  root.replace(tree)
  for (const child of tree.fsChildren) {
    child.root = keep(child) ? root : null
  }
  return root
}

const dependencies = tree => {
  const root = tree.isLink ? tree.target : tree
  const { dependencies = {} } = root.package
  for (const [name, node] of root.children.entries()) {
    const spec = node.isLink ? rules.file + node.realpath : rules.default
    dependencies[name] = dependencies[name] || spec
  }
  root.package = { ...root.package, dependencies }
}

module.exports = { synthesize, transform, extend, reapply, transplant, dependencies }
