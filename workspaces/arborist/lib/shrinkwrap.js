'use strict'

const { resolve, basename } = require('node:path')
const { stat, readFile } = require('node:fs/promises')
const { call } = require('../../arb-client.cjs')
const { call: request } = require('../../bridge.cjs')
const { log } = require('../../log.cjs')
const choose = require('../../arb-decision.cjs')
const { metadata, checkYarnLock } = require('../../arb-lock-meta.cjs')
const legacy = require('../../arb-legacy-lock.cjs')
const addEdge = require('../../arb-lock-edge.cjs')
const parse = require('../../arb-lock-document.cjs')
const validate = require('../../arb-hidden-lock.cjs')
const { rebuild, project } = require('../../arb-lock-commit.cjs')
const format = require('../../arb-lock-format.cjs')
const save = require('../../arb-lock-save.cjs')
const relpath = require('./relpath.js')
const YarnLock = require('./yarn-lock.js')
const rules = call('arb.lockLoad', null)

// Parse errors are recoverable inside load(). Transport failures must
// remain visible even when reading the optional Yarn file.
const recover = error => {
  if (error.code?.startsWith('EAPI')) {
    throw error
  }
}

const absent = fallback => error => {
  if (error.code === 'ENOENT') {
    return fallback
  }
  throw error
}

const filenames = state => rules.files[+!!state.hiddenLockfile].map(name => state.path + '/' + name)

const opened = (state, lock) => {
  state.filename = resolve(state.path, rules.files[+!!state.hiddenLockfile][0])
  state.type = basename(state.filename)
  state.loadedFromDisk = !!lock
}

const initialize = (state, data) => {
  if (data.lockfileVersion > rules.maxVersion) {
    call('arb.lockLoad', ['future', String(data.lockfileVersion)])
  }
  const source = choose(rules.version, {
    requested: () => state.lockfileVersion,
    provided: () => data.lockfileVersion,
    v1: () => data.lockfileVersion === 1,
  })
  const version = source === 'request' ? state.lockfileVersion :
    source === 'input' ? data.lockfileVersion : rules.defaultVersion
  state.data = { ...data, lockfileVersion: version, requires: true,
    packages: data.packages || {}, dependencies: data.dependencies || {} }
  state.originalLockfileVersion = data.lockfileVersion
  state.packageExtensionsHash = data.packages?.['']?.packageExtensionsHash || null
  state.npmExtensionHash = data.packages?.['']?.npmExtensionHash || null
  if (!state.lockfileVersion) {
    state.lockfileVersion = state.data.lockfileVersion = version
  }
  state.ancientLockfile = choose(rules.ancient, {
    loaded: () => state.loadedFromDisk,
    modern: () => data.lockfileVersion >= 2,
    requires: () => data.requires,
  })
  return choose(rules.legacy, { dependencies: () => data.dependencies, packages: () => data.packages })
}

const fill = (state, node) => {
  const { resolved, integrity, version } = state.get(node.path)
  const fixed = !resolved ? null : /^file:/.test(resolved)
    ? 'file:' + resolve(state.path, resolved.slice(5)) : resolved
  const resolvedOk = !resolved || !node.resolved || node.resolved === fixed
  const integrityOk = !integrity || !node.integrity || node.integrity === integrity
  const versionOk = !version || !node.version || version === node.version
  const accept = choose(rules.accept, {
    any: () => resolved || integrity || version,
    resolved: () => resolvedOk, integrity: () => integrityOk, version: () => versionOk,
  })
  const next = accept ? { resolved: fixed, integrity }
    : Shrinkwrap.metaFromNode(node, state.path, state.resolveOptions)
  node.resolved = node.resolved || next.resolved || null
  node.integrity = node.integrity || next.integrity || null
}

class Shrinkwrap {
  #waiting = new Map()

  static get defaultLockfileVersion () {
    return rules.defaultVersion
  }

  static load (options) {
    return new Shrinkwrap(options).load()
  }

  static get keyOrder () {
    return rules.order
  }

  static async reset (options) {
    const state = new Shrinkwrap(options)
    state.reset()
    const [lock] = await state.resetFiles
    opened(state, lock)
    return state
  }

  static metaFromNode (node, path, options = {}) {
    return metadata(node, path, options)
  }

  constructor (options = {}) {
    const { path, indent = 2, newline = '\n', hiddenLockfile = false, lockfileVersion,
      resolveOptions = {} } = options
    const mode = choose(rules.initial, {
      hidden: () => hiddenLockfile, requested: () => lockfileVersion,
    })
    this.lockfileVersion = mode === 'default' ? rules.defaultVersion :
      mode === 'parse' ? parseInt(lockfileVersion, 10) : null
    this.tree = null
    this.path = resolve(path || '.')
    this.filename = null
    this.data = null
    this.indent = indent
    this.newline = newline
    this.loadedFromDisk = false
    this.type = null
    this.yarnLock = null
    this.hiddenLockfile = hiddenLockfile
    this.loadingError = null
    this.resolveOptions = resolveOptions
  }

  checkYarnLock (spec, options = {}) {
    return checkYarnLock(this, spec, options)
  }

  reset () {
    this.tree = null
    this.#waiting = new Map()
    this.packageExtensionsHash = null
    this.npmExtensionHash = null
    const version = this.lockfileVersion || rules.defaultVersion
    this.originalLockfileVersion = version
    this.data = { lockfileVersion: version, requires: true, packages: {}, dependencies: {} }
  }

  get loadFiles () {
    return Promise.all(filenames(this).map(file => readFile(file, 'utf8').catch(absent(''))))
  }

  get resetFiles () {
    return Promise.all(filenames(this).slice(0, 1).map(file => stat(file)
      .then(info => info.isFile(), absent(null))))
  }

  inferFormattingOptions (packageJSONData) {
    const { [Symbol.for('indent')]: indent, [Symbol.for('newline')]: newline } = packageJSONData
    if (indent !== undefined) {
      this.indent = indent
    }
    if (newline !== undefined) {
      this.newline = newline
    }
  }

  async load () {
    let data
    try {
      const [lock, yarn] = await this.loadFiles
      opened(this, lock)
      if (yarn) {
        this.yarnLock = new YarnLock()
        try {
          this.yarnLock.parse(yarn)
        } catch (error) {
          recover(error)
        }
      }
      data = parse(lock || '{}')
      this.inferFormattingOptions(data)
      if (this.hiddenLockfile && data.packages) {
        await validate(this.path, this.filename, data.packages)
      }
    } catch (error) {
      recover(error)
      const file = typeof this.filename === 'string' ? relpath(this.path, this.filename) : this.path
      log.verbose('shrinkwrap', 'failed to load ' + file, error.message)
      this.loadingError = error
      this.loadedFromDisk = false
      this.ancientLockfile = false
      data = {}
    }
    if (initialize(this, data)) {
      legacy.convert(this, await request('arb.lockRoot', this.path))
    }
    return this
  }

  delete (nodePath) {
    legacy.remove(this, this.#waiting, nodePath)
  }

  get (nodePath) {
    return legacy.get(this, this.#waiting, loc => this.#update(loc), nodePath)
  }

  add (node) {
    if (!this.data) {
      throw new Error(legacy.notLoaded)
    }
    const loc = relpath(this.path, node.path)
    if (node.path === this.path) {
      this.tree = node
    }
    if (node.resolved === null || node.integrity === null) {
      fill(this, node)
    }
    this.#waiting.set(loc, node)
  }

  addEdge (edge) {
    addEdge(this, edge, this.#waiting)
  }

  #update (loc) {
    const node = this.#waiting.get(loc)
    this.#waiting.delete(loc)
    this.data.packages[loc] = Shrinkwrap.metaFromNode(node, this.path, this.resolveOptions)
  }

  commit () {
    if (this.tree) {
      rebuild(this, Shrinkwrap.metaFromNode)
    } else if (this.#waiting.size > 0) {
      for (const loc of this.#waiting.keys()) {
        this.#update(loc)
      }
    }
    if (!this.lockfileVersion) {
      this.lockfileVersion = rules.defaultVersion
    }
    return project(this)
  }

  toJSON () {
    if (!this.data) {
      throw new Error(legacy.notLoaded)
    }
    return this.commit()
  }

  toString (options = {}) {
    return format(this, rules.order, options)
  }

  save (options = {}) {
    return save(this, options)
  }
}

module.exports = Shrinkwrap
