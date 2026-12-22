'use strict'

const { homedir } = require('node:os')
const { resolve } = require('node:path')
const { call, problem } = require('../../bridge.cjs')
const { callSync } = require('../../exec-pure.cjs')

const edges = node => Array.from(node.edgesIn || [], edge => [edge.name, edge.spec])
const links = node => Array.from(node.linksIn || [], target =>
  [target.isRegistryDependency === true, target.resolved || '', edges(target)])

// Copy the graph evidence separately from the manifest. Its name and
// version are used for diagnostics, never as an inbound dependency.
const project = node => {
  const base = resolve(node.root?.path || '.')
  const pkg = node.package || {}
  const scripts = pkg.scripts || {}
  const manifest = {
    version: pkg.version || '',
    gypfile: pkg.gypfile,
    hasInstallScript: node.hasInstallScript === true,
    scripts: { preinstall: scripts.preinstall, install: scripts.install,
      postinstall: scripts.postinstall, prepare: scripts.prepare },
  }
  const registry = node.isRegistryDependency
  return [base, resolve(node.root?.realpath || base), node.path ? resolve(node.path) : '',
    node.realpath || '', String(pkg.name || node.name), manifest,
    typeof registry === 'boolean' ? registry : null, !!node.version, node.resolved || '',
    edges(node), links(node), node.edgesIn?.size === 0, !!node.isInStore,
    !!node.isProjectRoot, !!node.isWorkspace, !!node.isLink, !!node.inBundle, !!node.inert,
    !!node.extraneous && !node.parent, node.linksIn?.size === 0]
}

const strictAllowScriptsPreflight = async (arb, opts) => {
  const mode = [!!opts.strictAllowScripts, opts.ignoreScripts === true,
    opts.dangerouslyAllowAllScripts === true]
  if (!callSync('exec.required', mode)) {
    return
  }
  const policy = Object.fromEntries(Object.entries(opts.allowScripts || {})
    .filter(([, value]) => typeof value === 'boolean'))
  if (!arb.idealTree) {
    await arb.buildIdealTree(opts)
  }
  const inventory = arb.idealTree?.inventory
  if (typeof inventory?.values !== 'function') {
    throw problem('EINVALIDTREE', 'Missing ideal tree inventory for strict script review')
  }
  await call('exec.review', [homedir(), policy, Array.from(inventory.values(), project)])
}

module.exports = strictAllowScriptsPreflight
