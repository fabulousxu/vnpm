'use strict'

const { join, resolve } = require('node:path')
const { call: callSync } = require('../../config-client.cjs')
const { events: { log } } = require('../../config-io.cjs')
const describe = require('./type-description.js')
const warningSources = new Set(callSync('config.flags', null))
const exportEnv = require('./set-envs.js')
const validation = require('../../config-validation.cjs')
const storage = require('../../config-save.cjs')
const credentials = require('../../config-credential.cjs')
const projects = require('../../config-project.cjs')
const loader = require('../../config-load.cjs')
const typeDefs = require('./type-defs.js')
const parseField = require('./parse-field.js')
const { Store, getTypesFromDefinitions, layers, before, owner, read, valid, loadOrder } = require('../../config-store.cjs')

const steps = {
  default: ['loadDefaults', false], builtin: ['loadBuiltinConfig', true],
  cli: ['loadCLI', false], env: ['loadEnv', false], project: ['loadProjectConfig', true],
  user: ['loadUserConfig', true], global: ['loadGlobalConfig', true],
}

class Config {
  #store
  #loaded = false
  #export
  #warnings = []
  #unknown = []

  static get typeDefs () { return typeDefs }

  constructor ({ definitions, shorthands, flatten, nerfDarts = [], npmPath, env = process.env,
    argv = process.argv, platform = process.platform, execPath = process.execPath, cwd = process.cwd(),
    excludeNpmCwd = false, warn = true, setEnvs = true }) {
    this.nerfDarts = nerfDarts
    this.definitions = definitions
    const { types, defaults, deprecated } = getTypesFromDefinitions(definitions)
    this.deprecated = deprecated
    this.#store = new Store(this, flatten)
    this.#export = setEnvs
    this.types = types
    this.shorthands = shorthands
    this.defaults = defaults
    this.npmPath = npmPath
    this.npmBin = join(npmPath, 'bin/npm-cli.js')
    this.argv = argv
    this.env = env
    this.execPath = execPath
    this.platform = platform
    this.cwd = cwd
    this.excludeNpmCwd = excludeNpmCwd
    this.globalPrefix = null
    this.localPrefix = null
    this.localPackage = null
    this.home = null
    this.data = layers()
    this.sources = new Map()
    this.warn = warn
  }

  get list () { return Array.from(this.data.values(), item => item.data).reverse() }
  get loaded () { return this.#loaded }
  get prefix () { return read(this, 'global') ? this.globalPrefix : this.localPrefix }

  find (key) {
    before(this, 'read')
    return owner(this, key)
  }

  get (key, where) {
    before(this, 'read')
    return read(this, key, where)
  }

  set (key, val, where = 'cli') {
    this.#store.change('set', where, key, val)
  }

  get flat () { return this.#store.flat() }

  delete (key, where = 'cli') {
    this.#store.change('delete', where, key)
  }

  async load () {
    if (this.loaded) {
      throw new Error('attempting to load npm config multiple times')
    }
    for (const name of loadOrder) {
      const [method, pending] = steps[name]
      const run = this[method]()
      if (pending) {
        await run
      }
    }
    this.#loaded = true
    this.globalPrefix = this.get('prefix')
    if (this.#export) {
      this.setEnvs()
    }
  }

  loadDefaults () { loader.defaults(this) }
  loadHome () { this.home = loader.home(this) }
  loadGlobalPrefix () { this.globalPrefix = loader.globalPrefix(this) }
  loadEnv () { loader.environment(this) }
  loadCLI () { loader.cli(this) }

  get valid () { return validation.current(this) }
  validate (where) { return validation.validate(this, where) }
  repair (problems) { validation.repair(this, problems) }

  isDefault (key) { return owner(this, key) === 'default' }

  invalidHandler (k, val, type, source, where) {
    log.warn('invalid config', k + '=' + JSON.stringify(val), 'set in ' + source)
    this.data.get(where)[valid] = false
    if (Array.isArray(type)) {
      type = [typeDefs.url.type, typeDefs.path.type].find(t => type.includes(t)) || type
    }
    const all = describe(type)
    const options = all.filter(t => t !== Array)
    const message = callSync('config.flags', ['usage', options.length === 1, options.length > 1,
      all.includes(Array)])
    const values = options.length === 1 ? options[0] :
      [...new Set(options.map(v => typeof v === 'string' ? v : JSON.stringify(v)))].join(', ')
    log.warn('invalid config', message, values)
  }

  abbrevHandler (short, long) {
    callSync('config.flags', ['abbrev', String(short), String(long)])
  }

  unknownHandler (key, next) {
    if (next) {
      this.queueWarning(...callSync('config.flags', ['positional', String(next)]))
    }
  }

  checkUnknown (where, key, source = null) {
    if (this.definitions[key]) {
      return
    }
    const scoped = key.includes(':')
    const name = scoped && key.split(':').at(-1)
    const known = scoped && !!(this.definitions[name] || this.nerfDarts.includes(name))
    const decision = callSync('config.unknown', [String(where), key, false, known])
    if (decision) {
      const [baseKey, warning] = decision
      this.#unknown.push({ where, key, baseKey, source: source ?? this.data.get(where)?.source ?? null })
      if (warning) {
        this.queueWarning(...warning)
      }
    }
  }

  getUnknownConfigs (where) {
    return this.#unknown.filter(row => where ? row.where === where : !warningSources.has(row.where))
  }

  parseField (f, key, listElement = false) {
    return parseField(f, key, this, listElement)
  }

  loadBuiltinConfig () { return loader.loadFile(this, resolve(this.npmPath, 'npmrc'), 'builtin') }
  async loadProjectConfig () { await projects.project(this) }
  async loadLocalPrefix () { await projects.local(this) }
  loadUserConfig () { return loader.loadFile(this, read(this, 'userconfig'), 'user') }
  loadGlobalConfig () { return loader.loadFile(this, read(this, 'globalconfig'), 'global') }

  async save (where) { await storage.save(this, where) }
  clearCredentialsByURI (uri, level = 'user') { credentials.clear(this, uri, level) }
  setCredentialsByURI (uri, values) { credentials.set(this, uri, values) }
  getCredentialsByURI (uri) { return credentials.get(this, uri) }
  setEnvs () { exportEnv(this) }

  removeWarning (key) {
    this.#warnings = this.#warnings.filter(item => item.type !== key)
  }

  getUnknownPositionals () {
    return this.#warnings.filter(item => item.type.startsWith('unknown:'))
      .map(item => item.type.slice('unknown:'.length))
  }

  removeUnknownPositional (value) {
    this.removeWarning('unknown:' + value)
  }

  queueWarning (type, ...args) {
    if (this.warn) {
      log.warn(...args)
    } else {
      this.#warnings.push({ type, args })
    }
  }

  logWarnings () {
    for (const item of this.#warnings) {
      log.warn(...item.args)
    }
    this.#warnings = []
  }
}

module.exports = Config
module.exports.getTypesFromDefinitions = getTypesFromDefinitions
