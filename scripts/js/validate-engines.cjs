'use strict'

// test/lib/cli/validate-engines.js. Observe both real modules as well as
// the mock package and Node versions supplied to the original unit test.
const assert = require('node:assert/strict')
const { EventEmitter } = require('node:events')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { compileFunction } = require('node:vm')
const [reference, app] = process.argv.slice(2)
const events = ['uncaughtException', 'unhandledRejection']

function observe (root, metadata, version, prior, fault) {
  const path = resolve(root, 'lib/cli/validate-engines.js')
  const host = Object.assign(new EventEmitter(), { version, exit: code => { host.exitCode = code } })
  const load = id => {
    assert.equal(id, '../../package.json')
    return metadata || JSON.parse(readFileSync(resolve(root, 'package.json')))
  }
  const logs = []
  const adapter = { error: e => logs.push(e instanceof Error ? e.message : e) }
  const mod = {}
  compileFunction(readFileSync(path, 'utf8'), ['module', 'require', 'console'], { filename: path })(
    mod, load, adapter)
  const listener = () => {}
  if (prior) for (const event of events) host.on(event, listener)
  const count = increment => {
    for (const event of events) {
      assert.equal(host.listenerCount(event), Number(prior) + increment)
      if (prior) assert.equal(host.listeners(event)[0], listener)
    }
  }
  count(0)
  const observed = mod.exports(host, () => {
    count(1)
    return (actual, info) => {
      assert.equal(actual, host)
      return info
    }
  })
  count(1)
  if (fault) {
    if (fault === 'other') {
      const error = new Error('application failure')
      assert.throws(() => host.emit(events[0], error), e => e === error)
      assert.equal(host.exitCode, undefined)
      assert.deepEqual(logs, [])
    } else {
      host.emit(fault, new SyntaxError('unsupported syntax'))
      assert.equal(host.exitCode, 1)
      assert.equal(logs.length, 2)
      assert.equal(logs[1], 'unsupported syntax')
    }
  }
  observed.off()
  count(0)
  observed.off()
  count(0)
  const { node, npm, engines, unsupportedMessage } = observed
  return { node, npm, engines, unsupportedMessage, logs }
}

let total = 0
for (const mock of [true, false]) {
  const meta = mock ? { version: '1.2.3', engines: { node: '>=0' } } : null
  const version = mock ? 'v4.5.6' : process.version
  for (const prior of [false, true]) {
    for (const fault of [null, ...events, 'other']) {
      const pair = [reference, app].map(root => observe(root, meta, version, prior, fault))
      assert.deepEqual(pair[1], pair[0])
      if (mock) {
        assert.equal(pair[1].node, 'v4.5.6')
        assert.equal(pair[1].npm, 'v1.2.3')
        assert.equal(pair[1].engines, '>=0')
        assert.equal(pair[1].unsupportedMessage, 'npm v1.2.3 does not support Node.js v4.5.6. ' +
          'This version of npm supports the following node versions: `>=0`. ' +
          'You can find the latest version at https://nodejs.org/.')
      }
      total++
    }
  }
}
assert.equal(total, 16)
process.stdout.write(JSON.stringify({ total }))
