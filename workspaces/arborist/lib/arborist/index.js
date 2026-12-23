'use strict'

const EventEmitter = require('node:events')
const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { call } = require('../../../arb-client.cjs')
const choose = require('../../../arb-decision.cjs')
const Tracker = require('../tracker.js')
const ideal = require('../../../arb-ideal-entry.cjs')
const Builder = require('./rebuild.js')
const Reifier = require('./reify.js')
const IsolatedReifier = require('./isolated-reifier.js')
const VirtualLoader = require('./load-virtual.js')
const ActualLoader = require('./load-actual.js')
const workspaces = require('../../../arb-workspace-set.cjs')
const discover = require('../../../arb-workspace-disk.cjs')
const { saveTypeMap } = require('../add-rm-pkg-deps.js')
const PackumentCache = require('../packument-cache.js')
const rules = call('arb.constructor', null)

const address = registry => {
  if (typeof registry === 'string') {
    return call('arb.constructor', registry)
  }
  return registry.replace(/(?<!\/)\/+$/, '') + '/'
}

const version = value => {
  if (value == null) {
    return null
  }
  if (rules.versions.includes(value)) {
    return value
  }
  throw new TypeError(rules.invalidVersion + value)
}

const strategy = opts => {
  const pick = choose(rules.strategy, {
    global: () => opts.global, configured: () => opts.installStrategy,
  })
  return pick === 'setting' ? opts.installStrategy : pick
}

const normal = (opts, ctor) => ({
  nodeVersion: process.version,
  ...opts,
  Arborist: ctor(),
  allowScripts: opts.allowScripts ?? null,
  binLinks: !('binLinks' in opts) || !!opts.binLinks,
  cache: opts.cache || homedir() + rules.cache,
  dangerouslyAllowAllScripts: !!opts.dangerouslyAllowAllScripts,
  dryRun: !!opts.dryRun,
  formatPackageLock: !('formatPackageLock' in opts) || !!opts.formatPackageLock,
  force: !!opts.force,
  global: !!opts.global,
  ignoreScripts: !!opts.ignoreScripts,
  installStrategy: strategy(opts),
  lockfileVersion: version(opts.lockfileVersion),
  packageLockOnly: !!opts.packageLockOnly,
  packumentCache: opts.packumentCache || new PackumentCache(),
  path: opts.path || rules.path,
  rebuildBundle: !('rebuildBundle' in opts) || !!opts.rebuildBundle,
  replaceRegistryHost: opts.replaceRegistryHost,
  savePrefix: 'savePrefix' in opts ? opts.savePrefix : rules.prefix,
  scriptShell: opts.scriptShell,
  usePackageLock: 'packageLock' in opts ? opts.packageLock : true,
  workspaces: opts.workspaces || [],
  workspacesEnabled: opts.workspacesEnabled !== false,
})

class Arborist extends IsolatedReifier(Reifier(Builder(VirtualLoader(ActualLoader(Tracker(EventEmitter)))))) {
  #ideal

  constructor (options = {}) {
    process.emit('time', 'start', rules.timer)
    super(options)
    const { follow = false, installStrategy = rules.default, strictPeerDeps = false, global } = options
    this.#ideal = ideal.create({ follow: !!follow, strictPeerDeps: !!strictPeerDeps,
      strategy: global ? rules.globalStrategy : installStrategy })
    this[Symbol.for('updateAll')] = false
    this[Symbol.for('updateNames')] = []
    this[Symbol.for('resolvedAdd')] = []
    const cwd = process.cwd()
    this[Symbol.for('realpathCache')] = new Map([[cwd, cwd]])
    this[Symbol.for('statCache')] = new Map()
    this[Symbol.for('flagsSuspect')] = false
    this[Symbol.for('trashList')] = new Set()
    this[Symbol.for('bundledPayloadPaths')] = new Set()

    options.registry = this.registry = address(options.registry || '')
    const { actualTree, global: globalMode, idealTree = null, installLinks = false,
      legacyPeerDeps = false, virtualTree, workspaces } = options
    if (choose(rules.conflict, { filtered: () => workspaces?.length, global: () => globalMode })) {
      throw new Error(rules.global)
    }

    this.actualTree = actualTree
    this.idealTree = idealTree
    this.installLinks = installLinks
    this.legacyPeerDeps = legacyPeerDeps
    this.virtualTree = virtualTree
    this.options = normal(options, () => this.constructor)
    const useDefault = choose(rules.replace, {
      absent: () => !this.options.replaceRegistryHost, npmjs: () => this.options.replaceRegistryHost === 'npmjs',
    })
    this.replaceRegistryHost = this.options.replaceRegistryHost =
      useDefault ? rules.registry : this.options.replaceRegistryHost
    if (choose(rules.save, { specified: () => options.saveType, unknown: () => !saveTypeMap.get(options.saveType) })) {
      throw new Error(rules.invalidSave + `${options.saveType}`)
    }
    this.cache = resolve(this.options.cache)
    this.diff = null
    this.path = resolve(this.options.path)
    this.scriptsRun = new Set()
    process.emit('time', 'end', rules.timer)
  }

  async [Symbol.for('setWorkspaces')] (node) {
    const entries = await discover({ cwd: node.path, pkg: node.package })
    if (entries.size) {
      node.workspaces = entries
    }
    return node
  }

  workspaceNodes (tree, names) {
    return workspaces.nodes(tree, names)
  }

  workspaceDependencySet (tree, names, includeWorkspaceRoot) {
    return workspaces.include(tree, this.workspaceNodes(tree, names), includeWorkspaceRoot)
  }

  excludeWorkspacesDependencySet (tree) {
    return workspaces.exclude(tree)
  }

  async buildIdealTree (options = {}) {
    return ideal.run(this, this.#ideal, options)
  }

  async lockfileString (options = {}) {
    await this.buildIdealTree(options)
    return this.idealTree.meta.toString(options)
  }

  get explicitRequests () {
    return new Set(this.#ideal.requests)
  }
}

module.exports = Arborist
