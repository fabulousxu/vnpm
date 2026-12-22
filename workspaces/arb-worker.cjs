'use strict'

// One serial client per worker. Keep application failures encoded until
// unpacked on the caller's thread, so they retain the normal JS prototype.
const { workerData: { port, mode } } = require('node:worker_threads')
const { open } = require('./calls.cjs')
const client = open(mode)
port.on('message', async ([latch, bytes]) => {
  try {
    if (bytes === null) {
      await client.close()
      port.postMessage({ closed: true })
      port.close()
    } else {
      const [, method, args] = JSON.parse(Buffer.from(bytes).toString('utf8'))
      port.postMessage({ frame: await client.frame(method, args) })
    }
  } catch (error) {
    let failure = error
    if (bytes !== null) {
      try {
        await client.close()
      } catch (cause) {
        failure = new AggregateError([error, cause], error.message + ' (close: ' + cause.message + ')')
      }
    }
    port.postMessage({ failure: { message: failure.message, code: error.code } })
    port.close()
  } finally {
    Atomics.store(latch, 0, 1)
    Atomics.notify(latch, 0)
  }
})
