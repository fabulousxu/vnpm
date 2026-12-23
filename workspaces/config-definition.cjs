'use strict'

const { call: callSync } = require('./config-client.cjs')
const types = require('./config/lib/type-defs.js')
const constructors = new Map([
  [Array, 'array'], [Boolean, 'boolean'], [Number, 'number'], [String, 'string'],
  [types.Umask.type, 'mask'], [Date, 'date'], [types.path.type, 'path'],
  [types.semver.type, 'semver'], [types.url.type, 'url'], [null, null],
])

const invoke = (op, arg) => callSync('config.definition', [op, arg])

const value = val => typeof val === 'string' ? JSON.stringify(val) : String(val)
const atom = type => {
  if (constructors.has(type)) {
    return constructors.get(type)
  }
  if (Array.isArray(type)) {
    // Nested alternatives are a single generic parameter in the outer group.
    const [[description]] = invoke('examples', [['', null, null, false, true, type.map(atom)]])
    return ['other', description]
  }
  return typeof type === 'string' ? ['literal', type] : ['other', String(type)]
}

const shape = def => [String(def.key), !!def.key, Object.getOwnPropertyNames(def), Object.keys(def)]
const sample = def => {
  const union = Array.isArray(def.type)
  const short = !def.usage && def.short ? String(def.short) : null
  const hint = !def.usage && def.hint ? String(def.hint) : null
  const types = def.typeDescription && def.usage && def.type !== Number ? [null]
    : (union ? def.type : [def.type]).map(atom)
  return [String(def.key), short, hint, def.default === false, union, types]
}

const init = (def, key, fields) => {
  def.key = key
  def.envExport = true
  return Object.assign(def, fields)
}
const finish = (def, [description, hint, usage]) => {
  def.typeDescription ||= description
  def.hint ||= hint
  def.usage ||= usage
  return def
}

class Definition {
  constructor (key, fields) {
    init(this, key, fields)
    this.validate()
    this.defaultDescription ||= value(this.default)
    finish(this, invoke('examples', [sample(this)])[0])
  }

  validate () {
    invoke('validate', shape(this))
  }

  describe () {
    const cols = Math.floor(Number(process.stdout.columns))
    const width = Number.isNaN(cols) ? 80 : Math.min(Number.MAX_SAFE_INTEGER, Math.max(0, cols))
    return callSync('config.help', [String(width), String(this.key), this.defaultDescription,
      this.typeDescription, this.description, this.deprecated || null,
      this.exclusive ? this.exclusive.join('`, `') : null, !!this.envExport])
  }
}

const build = entries => {
  const defs = entries.map(([key, fields]) => init(Object.create(Definition.prototype), key, fields))
  const values = invoke('build', defs.map(def => [shape(def), sample(def)]))
  return Object.fromEntries(defs.map((def, i) => {
    def.defaultDescription ||= value(def.default)
    return [def.key, finish(def, values[i])]
  }))
}

module.exports = { Definition, build }
