'use strict'

const t = require('tap')
const { EventEmitter } = require('node:events')
const inject = require('./fixtures/vnpm-inject.cjs')
const client = require('../vnpm-adapter/workspaces/arb-client.cjs')
const query = ['arb.paths', ['relative', '/a', '/a/b']]
const processFailure = { code: 'EAPIPROCESS' }

t.test('pure calls reuse a channel and release exit handlers', async t => {
  const listeners = () => ['beforeExit', 'exit'].map(e => process.listenerCount(e))
  const before = listeners()
  t.equal(client.call(...query), 'b')
  t.throws(() => client.call('arb.paths', false), { code: 'EAPIPROTOCOL' })
  for (const io of ['exec.manifest', 'config.discover', 'arb.retire', 'arb.canonicalHash']) {
    t.throws(() => client.call(io, null), { code: 'EAPIMETHOD' })
  }
  t.equal(client.call(...query), 'b')
  t.strictSame(listeners(), before.map(n => n + 1))
  client.close()
  client.close()
  t.strictSame(listeners(), before)
  t.equal(client.call(...query), 'b')
  client.close()
  t.strictSame(listeners(), before)
})

t.test('worker failure, missing message, deadline and bad frame', async t => {
  let queue
  let current
  class Worker extends EventEmitter {
    constructor () {
      super()
      current = this
    }
    unref () {}
    terminate () { this.disposed = true }
  }
  class MessageChannel {
    constructor () {
      this.port1 = {
        postMessage: ([latch]) => {
          if (queue !== 'timeout') {
            Atomics.store(latch, 0, 1)
          }
        },
        close: () => {},
      }
    }
  }
  const bad = inject('arb-client.cjs', {
    'node:worker_threads': { Worker, MessageChannel, receiveMessageOnPort: () => queue },
  })
  const failure = (item, expected) => {
    queue = item
    t.throws(() => bad.call(...query), expected)
    t.equal(current.disposed, true)
  }
  const { wait } = Atomics
  try {
    Atomics.wait = () => 'timed-out'
    failure('timeout', processFailure)
  } finally {
    Atomics.wait = wait
  }
  failure(undefined, processFailure)
  failure({ message: {} }, processFailure)
  failure({ message: { failure: { message: 'missing' } } }, { message: 'missing', ...processFailure })
  failure({ message: { failure: { message: 'failed', code: 'EPIPE' } } }, { code: 'EPIPE' })
  queue = { message: { frame: ['vnpm/1', true, 17] } }
  t.equal(bad.call(...query), 17)
  current.emit('error', new RangeError('worker failed'))
  t.throws(() => bad.call(...query), { message: 'worker failed' })
  t.equal(current.disposed, true)
  t.equal(bad.call(...query), 17)
  t.throws(() => bad.close(), processFailure)
  t.equal(current.disposed, true)
})
