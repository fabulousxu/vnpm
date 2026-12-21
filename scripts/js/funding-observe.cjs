'use strict'

// Object identities and enumerable symbols must match independently of
// the two module instances' choice of Symbol and freshly allocated objects.
const capture = value => {
  const objects = new Map()
  const symbols = new Map()
  const label = key => {
    if (typeof key !== 'symbol') {
      return key
    }
    if (!symbols.has(key)) {
      symbols.set(key, symbols.size)
    }
    return [key.description, symbols.get(key)]
  }
  const visit = obj => {
    if (!obj || typeof obj !== 'object') {
      return ['value', obj]
    }
    if (objects.has(obj)) {
      return ['ref', objects.get(obj)]
    }
    const id = objects.size
    objects.set(obj, id)
    const proto = Object.getPrototypeOf(obj)
    const keys = Reflect.ownKeys(obj).map(k => {
      const d = Object.getOwnPropertyDescriptor(obj, k)
      return [label(k), d.enumerable, d.configurable, d.writable, visit(obj[k])]
    })
    return ['new', id, proto === null ? null : proto.constructor.name, keys]
  }
  return visit(value)
}

function observe (call, opts) {
  const events = []
  const log = (...args) => events.push(['log', ...args])
  const time = (...args) => events.push(['time', ...args])
  const end = () => {
    process.removeListener('log', log)
    process.removeListener('time', time)
  }
  const success = value => {
    end()
    return { data: capture(value), events, opts }
  }
  const failure = error => {
    end()
    return { name: error.name, message: error.message, error: { ...error }, events, opts }
  }
  process.on('log', log)
  process.on('time', time)
  try {
    const result = call()
    return result instanceof Promise ? result.then(success, failure) : success(result)
  } catch (error) {
    return failure(error)
  }
}

module.exports = { observe, capture }
