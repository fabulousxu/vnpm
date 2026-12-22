'use strict'

const { join } = require('node:path')
const typeDefs = require('./type-defs.js')
const parseField = require('./parse-field.js')
const { Store, getTypesFromDefinitions, layers, before, owner, read } = require('../../config-store.cjs')

class Config {
  #store
  #loaded = false
  #export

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

  isDefault (key) { return owner(this, key) === 'default' }

  parseField (f, key, listElement = false) {
    return parseField(f, key, this, listElement)
  }
}

module.exports = Config
module.exports.getTypesFromDefinitions = getTypesFromDefinitions
