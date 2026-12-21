'use strict'

const { Parser, Minipass } = require('./provider.cjs')
const { callSync } = require('./bridge.cjs')

class JSONStreamError extends Error {
  constructor (cause, site) {
    super(cause.message)
    Error.captureStackTrace(this, site)
  }

  get name () {
    return 'JSONStreamError'
  }
}

// Keep data properties even for keys that shadow an inherited setter.
const put = (object, key, value) => Object.defineProperty(object, key, {
  value, writable: true, configurable: true, enumerable: true,
})

class JSONStream extends Minipass {
  #parser = new Parser()
  #table
  #map
  #section
  #header = true
  #ending = false

  constructor (reply, map) {
    super({ objectMode: true })
    this.#table = callSync('registry.stream', reply)
    this.#map = typeof map === 'function' ? map : null
    const parser = this.#parser
    const onToken = parser.onToken
    parser.onToken = (token, value) => {
      if (parser.value && parser.key === '__proto__' && !Object.hasOwn(parser.value, parser.key)) {
        put(parser.value, parser.key, undefined)
      }
      onToken.call(parser, token, value)
    }
    parser.onValue = value => this.#accept(value)
    parser.onError = error => {
      const site = this.#ending ? this.end : this.write
      this.#ending = false
      this.emit('error', new JSONStreamError(error, site))
    }
  }

  #flush () {
    if (this.#section) {
      const section = this.#section
      this.#section = undefined
      this.emit(this.#header ? 'header' : 'footer', section)
      this.#header = false
    }
  }

  #accept (value) {
    const parser = this.#parser
    const stack = parser.stack
    const first = stack.length > 1 ? stack[1].key : parser.key
    const [selector, outside, inside] = this.#table
    const row = selector === null || first === selector ? inside : outside
    const action = row[Math.min(stack.length, 3)]
    if (action === 'metadata') {
      put(this.#section ||= {}, first, value)
    } else if (action !== 'skip') {
      if (this.#header) {
        this.#flush()
      }
      if (action !== 'flush') {
        if (value != null) {
          let result
          try {
            result = this.#project(action, value, parser.key)
          } catch (error) {
            // Never let malformed package metadata or a throwing mapper
            // escape the response callback as an uncaught exception.
            this.emit('error', error)
            return
          }
          if (result != null) {
            super.write(result)
          }
        }
        if (parser.value) {
          delete parser.value[parser.key]
        }
        for (const ancestor of stack) {
          ancestor.value = null
        }
      }
    }
  }

  #project (action, value, key) {
    if (action === 'pair') {
      return [key, value]
    }
    if (action === 'item') {
      return this.#map ? this.#map(value, [key]) : value
    }
    if (value.package.date) {
      value.package.date = new Date(value.package.date)
    }
    return action === 'detailed' ? value : value.package
  }

  write (data, encoding) {
    if (typeof data === 'string') {
      data = Buffer.from(data, encoding)
    } else if (!Buffer.isBuffer(data)) {
      return this.emit('error', new TypeError('Can only parse JSON from string or buffer input'))
    }
    this.#parser.write(data)
    return this.flowing
  }

  end (chunk, encoding) {
    this.#ending = true
    if (chunk) {
      this.write(chunk, encoding)
    }
    this.#flush()
    return super.end()
  }

  static get JSONStreamError () {
    return JSONStreamError
  }
}

module.exports = { JSONStream, put }
