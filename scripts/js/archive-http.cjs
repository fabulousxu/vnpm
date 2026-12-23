'use strict'

const assert = require('node:assert/strict')
const { createServer } = require('node:http')
const { networkInterfaces } = require('node:os')
const { createHash } = require('node:crypto')
const { appendFileSync } = require('node:fs')
const { setImmediate: tick } = require('node:timers/promises')
const { inspect } = require('node:util')

const sri = (alg, bytes) => alg + '-' + createHash(alg).update(bytes).digest('base64')
const redirect = (url, code = 302) => [code, { location: url }, '']
const payload = bytes => [200, { 'content-type': 'application/octet-stream' }, bytes]
const brief = obj => inspect(obj, { depth: 6, maxStringLength: 180, maxArrayLength: 25 })
const snapshot = data => ({
  bytes: data.toString('base64'),
  keys: Object.keys(data).slice(data.length), integrity: data.integrity,
  resolved: data.resolved, from: data.from,
})
const errorData = error => ({
  name: error.name, message: error.message, constructor: error.constructor.name,
  keys: Object.keys(error), own: JSON.parse(JSON.stringify(error)),
})

const serving = async (label, receive) => {
  const server = createServer(async (req, res) => {
    const parts = []
    for await (const part of req) {
      parts.push(part)
    }
    const [code, headers, bytes, beforeReply] = receive({ label, url: req.url, method: req.method,
      headers: req.rawHeaders, body: Buffer.concat(parts).toString('base64') })
    if (!code) {
      res.destroy()
      return
    }
    if (beforeReply) {
      await beforeReply()
    }
    res.writeHead(code, { date: 'Mon, 10 Jun 2024 08:00:00 GMT', ...headers })
    if (Buffer.isBuffer(bytes) && bytes.length > 3) {
      res.write(bytes.subarray(0, 3))
      await tick()
      res.end(bytes.subarray(3))
    } else {
      res.end(bytes)
    }
  })
  await new Promise(ready => server.listen(0, '127.0.0.1', ready))
  return { server, url: 'http://127.0.0.1:' + server.address().port }
}

const normalize = (events, elapsed) => events.map(event => {
  if (event[0] !== 'http' || typeof event[2] !== 'string') {
    return event
  }
  const output = [...event]
  output[2] = output[2].replace(/ (\d+)ms(?= |$)/, (part, ms) => {
    assert(Number(ms) <= elapsed)
    return ' 0ms'
  })
  return output
})

const suite = async (trace, fn) => {
  assert.deepStrictEqual(Object.keys(networkInterfaces()), ['lo'])
  let pending = []
  const wire = []
  const answer = message => {
    wire.push(message)
    return pending.shift() || [500, {}, 'unexpected request']
  }
  const a = await serving('origin', answer)
  const b = await serving('foreign', answer)
  const run = async (original, plan, task, extra) => {
    pending = [...plan]
    wire.length = 0
    const events = []
    const listener = (...args) => events.push(args)
    const start = Date.now()
    let value
    process.on('log', listener)
    try {
      value = { ok: snapshot(await task()) }
    } catch (e) {
      if (e instanceof assert.AssertionError) {
        throw e
      }
      value = { error: errorData(e) }
    } finally {
      await tick()
      process.removeListener('log', listener)
    }
    const stop = Date.now()
    const side = extra?.()
    const row = { ...value, wire: [...wire], rest: pending.length, events, side }
    appendFileSync(trace, JSON.stringify({ original, start, stop, row }) + '\n')
    return { ...row, events: normalize(events, stop - start) }
  }
  try {
    await fn(a.url, b.url, run, a.server)
  } finally {
    for (const { server } of [a, b]) {
      server.closeAllConnections()
      server.close()
    }
  }
}

module.exports = { suite, payload, redirect, brief, sri, snapshot }
