'use strict'

const t = require('tap')
const EventEmitter = require('node:events')
const setup = require('../vnpm-adapter/workspaces/arborist/lib/signal-handling.js')
const signals = require('../vnpm-adapter/workspaces/arborist/lib/signals.js')

t.test('unavailable signals, nonintegral limits and idempotent removal', t => {
  const saved = setup.process
  t.teardown(() => { setup.process = saved })
  for (const bound of [0, 0.5, 1, Infinity]) {
    const source = setup.process = new EventEmitter()
    source.setMaxListeners(bound)
    const all = source.listeners.bind(source)
    const add = source.on.bind(source)
    const remove = source.removeListener.bind(source)
    let calls = 0
    add(signals[0], () => { calls++ })
    source.listeners = key => {
      if (key === signals[1]) {
        throw new Error('unsupported lookup')
      }
      return all(key)
    }
    source.on = (key, fn) => {
      if (key === signals[2]) {
        throw new Error('unsupported event')
      }
      return add(key, fn)
    }
    source.removeListener = (key, fn) => {
      if (key === signals[2]) {
        throw new Error('unsupported removal')
      }
      return remove(key, fn)
    }
    const unload = setup(({ signal }) => {
      t.equal(signal, signals[0])
      calls++
    })
    t.equal(all(signals[2]).length, 0)
    t.equal(all(signals[3]).length, 1)
    source.emit(signals[0])
    t.equal(calls, 2)
    t.equal(all('beforeExit').length, 0)
    t.equal(all(signals[3]).length, 0)
    unload()
    t.equal(all(signals[0]).length, 1)
  }
  t.end()
})

t.test('a non-string platform marker does not select Linux or Windows', t => {
  const inject = require('./fixtures/vnpm-inject.cjs')
  const prior = Object.getOwnPropertyDescriptor(global, '__ARBORIST_FAKE_PLATFORM__')
  try {
    global.__ARBORIST_FAKE_PLATFORM__ = 1
    t.strictSame(inject('arborist/lib/signals.js', {}), [
      'SIGABRT', 'SIGALRM', 'SIGHUP', 'SIGINT', 'SIGTERM', 'SIGVTALRM', 'SIGXCPU',
      'SIGXFSZ', 'SIGUSR2', 'SIGTRAP', 'SIGSYS', 'SIGQUIT', 'SIGIOT',
    ])
  } finally {
    if (prior) {
      Object.defineProperty(global, '__ARBORIST_FAKE_PLATFORM__', prior)
    } else {
      delete global.__ARBORIST_FAKE_PLATFORM__
    }
  }
  t.end()
})
