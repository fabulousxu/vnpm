'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { createServer } = require('node:http')
const { networkInterfaces } = require('node:os')
const { closeSync, openSync, writeSync } = require('node:fs')
const { setImmediate: tick } = require('node:timers/promises')
const { inspect } = require('node:util')

assert.deepEqual(Object.keys(networkInterfaces()), ['lo'])
const old = createRequire(resolve(process.argv[2], 'package.json'))

const shape = value => {
  if (value === null || typeof value !== 'object') {
    return [typeof value, value]
  }
  if (Buffer.isBuffer(value)) {
    return ['buffer', value.toString('hex')]
  }
  if (value instanceof Date) {
    return ['date', value.valueOf()]
  }
  const proto = Object.getPrototypeOf(value)
  const fields = Object.keys(value).map(k => {
    const desc = Object.getOwnPropertyDescriptor(value, k)
    return [k, desc.configurable, desc.writable, shape(value[k])]
  })
  const description = [proto === null ? null : proto.constructor.name, fields]
  if (Array.isArray(value)) {
    description.push(value.length)
  }
  return description
}

const exportsOf = lib => {
  const result = []
  const walk = (path, obj) => {
    for (const key of Object.keys(obj)) {
      const fn = obj[key]
      const d = Object.getOwnPropertyDescriptor(obj, key)
      result.push([path + key, fn.name, fn.length, fn.constructor.name, d.configurable, d.writable])
      walk(path + key + '.', fn)
    }
  }
  if (typeof lib === 'function') {
    result.push(['', lib.name, lib.length, lib.constructor.name])
  }
  walk('', lib)
  return result
}

const observable = async (invoke, release) => {
  let kind = 'sync'
  const events = []
  try {
    let result = invoke()
    if (result instanceof Promise) {
      kind = 'promise'
      result = await result
    } else if (typeof result?.collect === 'function') {
      kind = 'stream'
      events.push([result.constructor.name, result.objectMode, result.readable, result.writable])
      result.on('header', data => events.push(['header', shape(data)]))
      result.on('footer', data => events.push(['footer', shape(data)]))
      result.on('data', data => {
        events.push(['data', shape(data)])
        if (release()) {
          result.pause()
          setImmediate(() => result.resume())
        }
      })
      result.on('end', () => events.push(['end']))
      result = await result.collect()
    }
    return { kind, events, result: shape(result) }
  } catch (error) {
    return { kind, events, error: { name: error.name, message: error.message, properties: shape(error) } }
  }
}

const runCases = async (filename, libs, tests) => {
  const fd = openSync(filename, 'wx', 0o600)
  const pairs = Object.fromEntries(Object.entries(libs).map(([tag, candidate]) => {
    const original = old(tag.startsWith('@npmcli/') ? tag : 'libnpm' + tag)
    assert.deepStrictEqual(exportsOf(candidate), exportsOf(original))
    return [tag, [original, candidate]]
  }))
  const counts = { direct: 0, protection: 0 }
  let requests
  let replies
  let release
  let released
  let timer
  const server = createServer(async (req, res) => {
    const bytes = []
    for await (const chunk of req) {
      bytes.push(chunk)
    }
    requests.push({ method: req.method, path: req.url, headers: req.headers, body: Buffer.concat(bytes) })
    const [status, value, extra, tail] = replies.shift() || [599, 'unplanned']
    res.writeHead(status, { date: 'Fri, 01 Mar 2024 12:00:00 GMT', ...extra })
    if (tail === undefined) {
      res.end(typeof value === 'string' ? value : JSON.stringify(value))
    } else {
      release = () => {
        released = true
        release = null
        clearTimeout(timer)
        res.end(tail)
      }
      timer = setTimeout(() => res.destroy(), 5000)
      res.write(value)
    }
  })
  await new Promise(ready => server.listen(0, '127.0.0.1', ready))
  const origin = 'http://127.0.0.1:' + server.address().port
  const base = { registry: origin + '/mock/', retry: { retries: 0 },
    ['//' + new URL(origin).host + '/mock/:_authToken']: 'fixture' }
  const one = async (native, tag, invoke, recipe) => {
    requests = []
    released = false
    release = null
    replies = [...recipe]
    const logs = []
    const effects = []
    const log = (...args) => logs.push(args)
    process.on('log', log)
    let state
    try {
      state = await observable(() => invoke(pairs[tag][Number(native)], { ...base }, effects), () => {
        if (release) {
          release()
          return true
        }
        return false
      })
      await tick()
    } finally {
      process.removeListener('log', log)
    }
    const raw = { original: !native, tag, state, logs, effects, requests, released, pending: replies.length }
    writeSync(fd, JSON.stringify(raw) + '\n')
    if (recipe.some(r => r[3] !== undefined)) {
      assert.equal(released, true, 'client must consume the first entry before EOF')
    }
    const normalized = logs.map(args => args[0] === 'http' ? args.map((value, i) =>
      i === 2 ? value.replace(/ \d+ms(?= |$)/, ' {elapsed}ms') : value) : args)
    return { state, effects, requests, released, pending: replies.length, logs: normalized }
  }
  const compare = async (tag, invoke, recipe = []) => {
    const a = await one(false, tag, invoke, recipe)
    const b = await one(true, tag, invoke, recipe)
    assert.equal(a.requests.length, recipe.length, inspect({ a, recipe, counts }, { depth: 8 }))
    assert.deepStrictEqual(b, a, inspect({ a, b, recipe, counts }, { depth: 11 }))
    counts.direct++
    return b
  }
  const protect = async (tag, invoke, recipe = []) => {
    const b = await one(true, tag, invoke, recipe)
    assert.equal(b.requests.length, recipe.length)
    ++counts.protection
    return b
  }
  const contrast = async (tag, invoke, referenceReplies, candidateReplies = []) => {
    const original = await one(false, tag, invoke, referenceReplies)
    const native = await one(true, tag, invoke, candidateReplies)
    assert.equal(original.requests.length, referenceReplies.length)
    assert.equal(native.requests.length, candidateReplies.length)
    counts.contrasts = (counts.contrasts || 0) + 1
    return { original, native }
  }
  try {
    await tests(compare, protect, origin, contrast)
    process.stdout.write(JSON.stringify(counts))
  } finally {
    clearTimeout(timer)
    server.close()
    closeSync(fd)
  }
}

module.exports = { runCases, shape }
