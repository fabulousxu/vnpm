'use strict'

const { call: callSync } = require('./config-client.cjs')
const { events: { log, time } } = require('./config-io.cjs')
const policy = callSync('config.store', null)
const rules = new Map(policy.levels.map(([name, mode, validate]) => [name, { mode, validate }]))
const valid = Symbol('valid')
const loadError = Symbol('loadError')
const immutable = () => { throw new Error(policy.immutable) }

class ConfigData {
  #data
  #source = null
  #raw = {}

  constructor (parent) {
    this.#data = Object.create(parent)
    this[valid] = true
  }

  get data () { return this.#data }
  get valid () { return this[valid] }
  set source (source) {
    if (this.#source) {
      throw new Error('cannot set ConfigData source more than once')
    }
    this.#source = source
  }

  get source () { return this.#source }
  set loadError (error) {
    if (this[loadError] || Object.keys(this.#raw).length) {
      throw new Error('cannot set ConfigData loadError after load')
    }
    this[loadError] = error
  }

  get loadError () { return this[loadError] }
  set raw (obj) {
    if (Object.keys(this.#raw).length || this[loadError]) {
      throw new Error('cannot set ConfigData raw after load')
    }
    this.#raw = obj
  }

  get raw () { return this.#raw }
}

const getTypesFromDefinitions = definitions => {
  const types = {}
  const defaults = {}
  const deprecated = {}
  for (const [key, def] of Object.entries(definitions)) {
    defaults[key] = def.default
    types[key] = def.type
    if (def.deprecated) {
      deprecated[key] = def.deprecated.trim().replace(/\n +/, '\n')
    }
  }
  return { types, defaults, deprecated }
}

const requireLayer = (where, file = false) => {
  const rule = rules.get(where)
  if (!rule || (file && rule.mode === null)) {
    throw new Error(policy.location + where)
  }
  return rule
}

const before = (config, action) => {
  if (!config.loaded) {
    throw new Error(policy.before[action])
  }
}

const deprecated = (config, key) => {
  if (config.deprecated[key]) {
    log.warn('config', key, config.deprecated[key])
  }
}

const read = (config, key, where = null) => {
  if (where !== null) {
    requireLayer(where)
  }
  const data = config.data.get(where || 'cli').data
  return where === null || Object.hasOwn(data, key) ? data[key] : undefined
}

const owner = (config, key) => {
  // String and symbol keys can be tested without invoking user-defined
  // coercions. For other keys keep the first-hit property access order.
  if (typeof key !== 'string' && typeof key !== 'symbol') {
    for (const data of config.list) {
      if (Object.hasOwn(data, key)) {
        return policy.levels.find(([s]) => config.data.get(s).data === data)[0]
      }
    }
    return null
  }
  let mask = 0
  for (const [i, [name]] of policy.levels.entries()) {
    if (Object.hasOwn(config.data.get(name).data, key)) {
      mask |= 1 << i
    }
  }
  return policy.owners[mask]
}

const layers = () => {
  const map = new Map()
  let parent = null
  for (const [name] of policy.levels) {
    const layer = new ConfigData(parent)
    parent = layer.data
    map.set(name, layer)
  }
  map.set = immutable
  map.delete = immutable
  return map
}

class Store {
  #config
  #flatten
  #cache = null

  constructor (config, flatten) {
    this.#config = config
    this.#flatten = flatten
  }

  flat () {
    if (!this.#cache) {
      const stop = time.start('config:load:flatten')
      this.#cache = {}
      for (const { data } of this.#config.data.values()) {
        this.#flatten.call(this.#config, data, this.#cache)
      }
      this.#cache.nodeBin = this.#config.execPath
      this.#cache.npmBin = this.#config.npmBin
      stop()
    }
    return this.#cache
  }

  change (action, where, key, val) {
    const config = this.#config
    before(config, action)
    const { mode } = requireLayer(where)
    const layer = config.data.get(where)
    if (action === 'set') {
      deprecated(config, key)
      layer.data[key] = val
      if (mode !== null) {
        layer.raw[key] = val
      }
    } else {
      delete layer.data[key]
      if (mode !== null) {
        delete layer.raw[key]
      }
    }
    layer[valid] = null
    this.#cache = null
  }
}

const checkLayer = where => rules.get(where).validate
const loadOrder = Object.freeze(policy.load)

module.exports = { Store, getTypesFromDefinitions, layers, before, deprecated, read, owner,
  requireLayer, checkLayer, loadOrder, valid, loadError }
