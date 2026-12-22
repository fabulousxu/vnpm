'use strict'

const { callSync } = require('../../bridge.cjs')
const [form, units] = callSync('arb.caseMap', null)
const simple = new Set(units)

const normalize = key => {
  if (typeof key === 'string') {
    for (let i = 0; i < key.length; i++) {
      if (!simple.has(key.charCodeAt(i))) {
        return key.normalize(form).toLowerCase()
      }
    }
  }
  return key
}

// Keep the last spelling and insertion order in the actual Map. Only
// the lookup index uses normalized keys. JS identity is retained for
// objects, symbols, undefined and all numeric values.
module.exports = class CIMap extends Map {
  #spelling = new Map()

  constructor (entries = []) {
    super()
    for (const [key, value] of entries) {
      this.set(key, value)
    }
  }

  get (key) {
    const id = normalize(key)
    if (this.#spelling.has(id)) {
      return super.get(this.#spelling.get(id))
    }
  }

  has (key) {
    const id = normalize(key)
    return this.#spelling.has(id) && super.has(this.#spelling.get(id))
  }

  set (key, value) {
    const id = normalize(key)
    if (this.#spelling.has(id)) {
      super.delete(this.#spelling.get(id))
    }
    this.#spelling.set(id, key)
    return super.set(key, value)
  }

  delete (key) {
    const id = normalize(key)
    if (this.#spelling.has(id)) {
      const spelling = this.#spelling.get(id)
      this.#spelling.delete(id)
      return super.delete(spelling)
    }
  }
}
