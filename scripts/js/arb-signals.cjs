'use strict'

const assert = require('node:assert/strict')
const EventEmitter = require('node:events')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const handling = require('../../workspaces/arborist/lib/signal-handling.js')
const signals = require('../../workspaces/arborist/lib/signals.js')
const reference = old('@npmcli/arborist/lib/signals.js')

const platforms = ['win32', 'linux', 'darwin', 'freebsd', 'android', 'sunos', 'aix', '', undefined, 123]
const platform = input => C => {
  const source = C === handling ? require : old
  const path = source.resolve(C === handling
    ? '../../workspaces/arborist/lib/signals.js' : '@npmcli/arborist/lib/signals.js')
  const prior = source.cache[path]
  const saved = Object.getOwnPropertyDescriptor(global, '__ARBORIST_FAKE_PLATFORM__')
  try {
    global.__ARBORIST_FAKE_PLATFORM__ = input
    delete source.cache[path]
    return source(path)
  } finally {
    source.cache[path] = prior
    if (saved) {
      Object.defineProperty(global, '__ARBORIST_FAKE_PLATFORM__', saved)
    } else {
      delete global.__ARBORIST_FAKE_PLATFORM__
    }
  }
}

const simulate = (index, mask, cap) => (setup, events) => {
  const list = setup === handling ? signals : reference
  const signal = list[index]
  class Fake extends EventEmitter {
    constructor () {
      super()
      this.pid = 4242
      this.setMaxListeners(cap)
    }
    kill (pid, name) {
      assert.equal(pid, this.pid)
      events.push(['relay', name])
    }
    listeners (name) {
      if (mask & 16 && name === list[(index + 1) % list.length]) {
        throw new Error('no such event')
      }
      return super.listeners(name)
    }
    on (name, fn) {
      if (mask & 32 && name === list[(index + 2) % list.length]) {
        throw new Error('no listener')
      }
      return super.on(name, fn)
    }
    removeListener (name, fn) {
      if (mask & 32 && name === list[(index + 2) % list.length]) {
        throw new Error('cannot remove')
      }
      return super.removeListener(name, fn)
    }
  }
  const source = new Fake()
  const snapshot = () => events.push([source.getMaxListeners(), source.eventNames().map(name =>
    [name, source.listeners(name).map(fn => fn.name)])])
  const saved = setup.process
  const emit = process.emitWarning
  const warnings = []
  try {
    process.emitWarning = function (warning, ...args) {
      if (warning?.name !== 'MaxListenersExceededWarning' || warning.emitter !== source) {
        return emit.call(process, warning, ...args)
      }
      warnings.push([warning.type, warning.count])
      events.push(['warning', warning.name, warning.message, warning.type, warning.count, ...args])
    }
    assert.equal(saved, process)
    setup.process = source
    if (mask & 1) {
      source.on(signal, () => events.push('external'))
    }
    const unload = setup(data => events.push(['a', data]))
    const other = mask & 2 && setup(data => events.push(['b', data]))
    snapshot()
    if (mask & 4) {
      unload()
      unload()
    }
    const result = [source.emit(signal), source.emit(signal)]
    snapshot()
    if (other && mask & 8) {
      other()
    }
    result.push(source.emit('beforeExit'), source.emit('beforeExit'))
    snapshot()
    unload()
    if (other) {
      other()
    }
    snapshot()
    assert.deepEqual(warnings, cap === 2.5 && (mask & 3) === 3 ? [[signal, 3]] : [])
    return result
  } finally {
    process.emitWarning = emit
    setup.process = saved
  }
}

const tests = async (compare, protect) => {
  for (const input of platforms) {
    const row = await compare(platform(input))
    assert.equal(row.state.error, undefined)
  }
  assert.deepEqual(signals, reference)
  for (const index of reference.keys()) {
    for (let mask = 0; mask < 64; mask++) {
      const row = await compare(simulate(index, mask, [1, 2, 0, Infinity, 0.5, 2.5][mask % 6]))
      assert.equal(row.state.error, undefined)
    }
  }
  for (const value of [0, {}, [], ['limit', -1, 1], ['limit', 0.5, 1], ['relay', -1],
    ['limit', Number.MAX_SAFE_INTEGER, 0], ['limit', 0, Number.MAX_SAFE_INTEGER + 1]]) {
    const { state } = await protect(() => call('arb.signals', value))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-signals', 'signal-handling', handling, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
