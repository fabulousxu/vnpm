'use strict'

const { Worker, MessageChannel, receiveMessageOnPort } = require('node:worker_threads')
const { options, problem, request, unpack } = require('./bridge.cjs')

const broken = () => problem('EAPIPROCESS', 'vnpm synchronous session failed')

const connect = mode => {
  const { port1, port2 } = new MessageChannel()
  const worker = new Worker(require.resolve('./arb-worker.cjs'), {
    workerData: { port: port2, mode }, transferList: [port2], execArgv: [], env: options().env,
  })
  worker.unref()
  let failure
  worker.on('error', error => { failure = error })
  return {
    exchange (message) {
      if (failure) {
        throw failure
      }
      const latch = new Int32Array(new SharedArrayBuffer(4))
      port1.postMessage([latch, message])
      if (Atomics.wait(latch, 0, 0, 30000) === 'timed-out') {
        throw broken()
      }
      const packet = receiveMessageOnPort(port1)
      if (!packet) {
        throw broken()
      }
      const reply = packet.message
      if (reply.failure) {
        throw problem(reply.failure.code || 'EAPIPROCESS', reply.failure.message)
      }
      if (message === null ? reply.closed !== true : !Array.isArray(reply.frame)) {
        throw broken()
      }
      return reply.frame
    },
    dispose () {
      port1.close()
      worker.terminate()
    },
  }
}

// Inputs (cwd, HOME, path handling, etc.) are explicit. Only pure operations
// use this transport. No remaining reference should keep the caller alive.
const session = (mode = true) => {
  let client
  let idle
  const reset = () => {
    process.off('beforeExit', close)
    process.off('exit', close)
    clearTimeout(idle)
    client.dispose()
    client = undefined
  }
  function close () {
    if (client) {
      try {
        client.exchange(null)
      } finally {
        reset()
      }
    }
  }
  const call = (method, args) => {
    const bytes = request(method, args)
    if (!client) {
      client = connect(mode)
      process.once('beforeExit', close)
      process.once('exit', close)
      idle = setTimeout(close, 2000).unref()
    }
    let response
    try {
      idle.refresh()
      response = client.exchange(bytes)
    } catch (error) {
      reset()
      throw error
    }
    return unpack(response)
  }
  return { call, close }
}

module.exports = { ...session(), exec: session('exec'), config: session('config') }
