'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')
const load = createRequire(resolve(process.argv[2], 'package.json'))
const Old = load('npm-registry-fetch/lib/json-stream.js')
const { JSONStream } = require('../../workspaces/json-stream.cjs')

const select = (reply, calls) => {
  switch (reply) {
    case 'pairs': return (value, [name]) => [name, value]
    case 'custom': return function (value, key) {
      calls.push([this.constructor.name, value, key])
      return value === 'skip' ? null : value === 'omit' ? undefined : { value, key }
    }
    case 'package':
    case 'detailed': return row => {
      if (row.package.date) {
        row.package.date = new Date(row.package.date)
      }
      return reply === 'package' ? row.package : row
    }
  }
}
const observe = (original, reply, parts, paused) => {
  const calls = []
  const map = select(reply, calls)
  const path = { pairs: '*', custom: '.*', items: '.*', package: 'objects.*', detailed: 'objects.*' }[reply]
  const parser = original ? Old.parse(path, map)
    : new JSONStream(reply === 'custom' ? 'items' : reply, reply === 'custom' ? map : undefined)
  const events = []
  const writes = []
  let consumed = 0
  parser.on('error', error => events.push([consumed, 'error', error.name, error.message,
    error instanceof parser.constructor.JSONStreamError, Object.keys(error)]))
  for (const name of ['data', 'header', 'footer', 'end', 'resume', 'pause', 'drain']) {
    parser.on(name, value => events.push([consumed, name, value]))
  }
  if (paused) {
    parser.pause()
  }
  for (const chunk of parts.slice(0, -1)) {
    consumed++
    writes.push(parser.write(chunk))
  }
  consumed++
  const end = parser.end(parts.at(-1)) === parser
  if (paused) {
    parser.resume()
  }
  return { calls, events, writes, end, length: parser.bufferLength, name: parser.constructor.name,
    readable: parser.readable, writable: parser.writable, objectMode: parser.objectMode }
}
const compare = (reply, parts, paused) => {
  const expected = observe(true, reply, parts, paused)
  const actual = observe(false, reply, parts, paused)
  assert.deepStrictEqual(actual, expected)
  ++tested
  return actual
}

let tested = 0
const entry = (name, date) => ({ package: { name, date, author: { name: '作家' } }, score: 0.5 })
const records = [entry('a', '2012-01-29'), null, entry('😀', 'invalid'), entry('c')]
const payloads = {
  normal: [{ alice: 'owner', bob: 'member', empty: '', bad: null }, [null, 'skip', false, 'omit', 0],
    [1, 2, { nested: ['a', { test: '🐣' }] }, true], { a: { x: 1 }, b: { z: true } },
    { users: ['a', 'b'], one: { a: 1, b: true } }, [[1], [2], [3]], records],
  search: [{ objects: records }, { total: 4, objects: records, time: 'today' },
    { before: { num: 1 }, ignored: [10, 20], objects: [], tail: 1 },
    { objects: [], other: [], total: 0 }, { objects: { nested: records[0] } },
    { total: 4, objects: records, last: { area: [1, 2, 3] } }, { notObjects: records }],
}
for (const reply of ['pairs', 'items', 'custom', 'package', 'detailed']) {
  const search = reply === 'package' || reply === 'detailed'
  const documents = [...(search ? payloads.search : payloads.normal), {}, [], null, false, 'unstructured']
  for (const json of documents.map(JSON.stringify).concat(['', '[[', '{"k":', '[{}x', '{not json', 'true false'])) {
    const data = Buffer.from(json)
    const chunks = [json]
    const half = Math.floor(data.length / 2)
    for (const parts of [chunks, [data.subarray(0, half), data.subarray(half)],
      [...data].map(v => Buffer.from([v])).concat([undefined])]) {
      for (const paused of [true, false]) {
        compare(reply, parts, paused)
      }
    }
  }
  compare(reply, [42, undefined], false)
  for (const part of [Buffer.from('x'), 'x']) {
    compare(reply, [part], true)
  }
}
const progressive = compare('pairs', ['{"one":"α",', '"two":"β",', '"three":"γ"}'], false)
assert.deepStrictEqual(progressive.events.filter(e => e[1] === 'data').map(e => e[0]), [1, 2, 3])
const many = Array.from({ length: 16384 }, (_, i) => String(i))
const bulk = compare('items', ['[' + many.join(',') + ']'], false)
assert.equal(bulk.events.filter(e => e[1] === 'data').length, many.length)
const sample = observe(false, 'items', ['[{"__proto__":{"user":"blocked"}}]'], false)
const record = sample.events.find(([, tag]) => tag === 'data')[2]
assert.equal(Object.getPrototypeOf(record), Object.prototype)
assert.deepStrictEqual(Object.keys(record), ['__proto__'])
assert.equal(record.user, undefined)
assert.deepStrictEqual(record.__proto__, { user: 'blocked' })
console.log(JSON.stringify({ tested, bulk: many.length, protection: 1 }))
