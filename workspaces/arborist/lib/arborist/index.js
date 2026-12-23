'use strict'

const EventEmitter = require('node:events')
const { resolve } = require('node:path')
const { homedir } = require('node:os')
const { call } = require('../../../arb-client.cjs')
const choose = require('../../../arb-decision.cjs')
const Tracker = require('../tracker.js')
const AuditReport = require('../audit-report.js')
const auditPlan = args => call('arb.audit', args)
const phase = auditPlan(null)
const ideal = require('../../../arb-ideal-entry.cjs')
const flags = require('../../../arb-ideal-flags.cjs')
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

// Keep the ideal-tree state on the same prototype as its readers.
// Loaders and the reifier can override the methods through super.
class IdealTreeBuilder extends Tracker(EventEmitter) {
  #ideal

  constructor (options) {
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
  }

  get explicitRequests () {
    return new Set(this.#ideal.requests)
  }

  async buildIdealTree (options = {}) {
    return ideal.run(this, this.#ideal, options)
  }

  async prune (options = {}) {
    return flags.prune(this, options)
  }
}

const Base = IsolatedReifier(Reifier(Builder(VirtualLoader(ActualLoader(IdealTreeBuilder)))))

class Arborist extends Base {
  constructor (options = {}) {
    process.emit('time', 'start', rules.timer)
    super(options)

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

  async audit (options = {}) {
    this.addTracker(phase)
    const problem = auditPlan(['start', !!this.options.global])
    if (problem) {
      throw Object.assign(new Error(problem.message), { code: problem.code })
    }
    const merged = { ...this.options, ...options }
    process.emit('time', 'start', phase)
    let tree
    for (const step of auditPlan(['load', merged.packageLock === false])) {
      if (step === 'actual') {
        await this.loadActual(merged)
      } else if (step === 'ideal') {
        await this.buildIdealTree()
        tree = this.idealTree
      } else {
        tree = await this.loadVirtual()
      }
    }
    for (const step of auditPlan(['filter', !!this.options.workspaces.length, !merged.workspacesEnabled])) {
      merged.filterSet = step === 'include'
        ? this.workspaceDependencySet(tree, this.options.workspaces, this.options.includeWorkspaceRoot)
        : this.excludeWorkspacesDependencySet(tree)
    }
    this.auditReport = await AuditReport.load(tree, merged)
    // The install begins while the audit timer is active. Leave its
    // promise pending until after the audit tracker has been closed.
    const result = auditPlan(['result', !!merged.fix]) === 'reify' ? this.reify(merged) : this.auditReport
    process.emit('time', 'end', phase)
    this.finishTracker(phase)
    return result
  }

  async lockfileString (options = {}) {
    await this.buildIdealTree(options)
    return this.idealTree.meta.toString(options)
  }

  async dedupe (options = {}) {
    const merged = { ...this.options, ...options }
    const tree = await this.loadVirtual().catch(() => this.loadActual())
    const keys = []
    const sizes = []
    for (const key of tree.inventory.query('name')) {
      keys.push(key)
      sizes.push(tree.inventory.query('name', key).size)
    }
    const { keep, preferDedupe } = call('arb.dedupe', sizes)
    const names = keys.filter((_, index) => keep[index])
    return this.reify({ ...merged, preferDedupe, update: { names } })
  }
}

module.exports = Arborist
