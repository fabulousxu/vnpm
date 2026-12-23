'use strict'

const { homedir } = require('node:os')
const { call } = require('./arb-client.cjs')
const { parse } = require('./arb-spec.cjs')
const { parameters, read } = require('./packument.cjs')
const { parse: decode } = require('./arb-lock-document.cjs')
const Advisory = require('./arb-report-range.cjs')
const storage = require('./arb-report-cache.cjs')
const step = args => call('arb.reportCalculator', args)
const rules = step(null)
const optionsKey = Symbol('options')
const cacheKey = Symbol('cache')
const packuments = Symbol('packuments')
const records = Symbol('cacheData')
const results = Symbol('advisories')
const start = timer => process.emit('time', 'start', timer)
const end = timer => process.emit('time', 'end', timer)

// A preloaded document completes without waiting for the filesystem.
// Compute only the pure ticket synchronously, then keep the normal reader.
const fetch = async (name, opts) => read(call('arb.reportDocument', parameters(parse(name), opts, false)), opts)

class Calculator {
  #io

  constructor (options = {}, io = { ...storage, fetch }) {
    this[optionsKey] = { ...options }
    this[cacheKey] = this[optionsKey].cache || homedir() + rules.cache
    this[optionsKey].cache = this[cacheKey]
    this[packuments] = new Map()
    this[records] = new Map()
    this[results] = new Map()
    this.#io = io
  }

  get cache () { return this[cacheKey] }
  get options () { return { ...this[optionsKey] } }

  async calculate (name, source) {
    const key = storage.key(name, source.id)
    const order = step(['start', this[results].has(key)])
    if (order[0] === 'memo') {
      return this[results].get(key)
    }
    const task = this.#compute(name, source, order)
    this[results].set(key, task)
    return task
  }

  async #compute (name, source, order) {
    const id = String(source.id)
    const key = storage.key(name, id)
    const timer = rules.calculate + key
    start(timer)
    const item = new Advisory(name, source)
    const times = step(['times', name, id, item.id])
    const queue = []
    for (const stage of order) {
      if (stage === 'cache:get') {
        queue.push(this.#record(item, times.read))
      } else if (stage === 'packument') {
        queue.push(this.#document(name, times.document))
      } else {
        const [record, doc] = await Promise.all(queue)
        start(times.load)
        item.load(record, doc)
        end(times.load)
      }
    }
    for (const stage of step(['finish', item.updated])) {
      if (stage === 'cache:put') {
        await this.#save(item, times.write)
      } else {
        this[results].set(key, item)
        end(timer)
      }
    }
    return item
  }

  async #record (item, timer) {
    const key = storage.key(item.name, item.id)
    if (this[records].has(key)) {
      return this[records].get(key)
    }
    start(timer)
    const task = this.#io.get(this.cache, item, this.options)
      .catch(() => null)
      .then(raw => {
        // An unreadable entry is a miss. A successfully read, invalid
        // document must still reject with its parser diagnostic.
        const value = decode(raw ?? '{}')
        end(timer)
        this[records].set(key, value)
        return value
      })
    this[records].set(key, task)
    return task
  }

  async #document (name, timer) {
    if (this[packuments].has(name)) {
      return this[packuments].get(name)
    }
    start(timer)
    const task = this.#io.fetch(name, this.options)
      .catch(() => ({ name, versions: {} }))
      .then(data => {
        end(timer)
        this[packuments].set(name, data)
        return data
      })
    this[packuments].set(name, task)
    return task
  }

  async #save (item, timer) {
    const key = storage.key(item.name, item.id)
    start(timer)
    const data = JSON.stringify(item)
    this[records].set(key, decode(data))
    // The calculated result survives a failed best-effort cache write.
    await this.#io.put(this.cache, item, data, this.options).catch(() => undefined)
    end(timer)
  }
}

module.exports = Calculator
