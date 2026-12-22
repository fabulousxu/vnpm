'use strict'

// Both sides here are vnpm. The upstream differential suites still run
// independently for every implementation called via this transport.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { networkInterfaces } = require('node:os')
const { spawnSync } = require('node:child_process')
const { setTimeout: pause } = require('node:timers/promises')
const bridge = require('../../workspaces/bridge.cjs')
const client = require('../../workspaces/arb-client.cjs')
const settle = job => {
  try {
    return ['value', job()]
  } catch (error) {
    return ['error', error.name, error.message, error.code, Object.entries(error)]
  }
}

const children = () => fs.readdirSync('/proc/self/task').flatMap(task => {
  try {
    return fs.readFileSync('/proc/self/task/' + task + '/children', 'utf8')
      .split(' ').filter(Boolean).map(Number)
  } catch (err) {
    if (err.code !== 'ENOENT') {
      throw err
    }
    return [] // A V8 thread may end between readdir and open.
  }
})
const pid = () => {
  const pids = children()
  assert.equal(pids.length, 1)
  const [child] = pids
  assert.equal(fs.readFileSync('/proc/' + child + '/cmdline', 'utf8'),
    bridge.binary + '\0--arb-calls\0')
  return child
}

const run = async () => {
  assert.deepEqual(Object.keys(networkInterfaces()), ['lo'])
  let protection = 0
  const record = data => {
    protection++
    fs.appendFileSync('arb-client.jsonl', JSON.stringify({ original: false, data }) + '\n')
  }
  const methods = [
    ['arb.paths', ['relative', '/a', '/a/b']],
    ['arb.caseMap', null],
    ['arb.debug', ['log', '2', 'title', 'one\ntwo', true]],
    ['arb.debug', ['enabled', '0', 'arborist', '', '', true]],
    ['arb.inventory', null],
    ['arb.paths', { test: 1 }],
    ['arb.unknown', ['invalid']],
    ['arb.change', null],
    ['arb.paths', ['portable', 'x'.repeat(131072) + '/路径']],
    ['arb.caseMap', false],
  ]
  const expected = methods.map(args => settle(() => bridge.callSync(...args)))
  const before = ['beforeExit', 'exit'].map(e => process.listenerCount(e))
  for (let i = 0; i < 12; i++) {
    const results = methods.map(args => settle(() => client.call(...args)))
    assert.deepStrictEqual(results, expected)
    record([i, results])
  }
  const live = pid()
  for (const name of ['exec.initial', 'config.discover', 'arb.retire', 'arb.canonicalHash',
    'exec.actual', 'exec.manifest', 'config.save', 'fund.isValidFunding']) {
    const result = settle(() => client.call(name, null))
    assert.equal(result[3], 'EAPIMETHOD')
    assert.equal(pid(), live)
    record([name, result])
  }
  const cyclic = {}
  cyclic.self = cyclic
  assert.throws(() => client.call('arb.debug', cyclic), TypeError)
  const reentrant = {
    toJSON () {
      return client.call(...methods[0])
    },
  }
  assert.equal(client.call('arb.paths', ['portable', reentrant]), 'b')
  assert.equal(pid(), live)
  record(['reentrant', live])
  process.kill(live, 'SIGKILL')
  const failure = settle(() => client.call(...methods[0]))
  assert.equal(failure[0], 'error')
  assert.ok(failure[3] && failure[3] !== 'EAPIMETHOD')
  assert.equal(client.call(...methods[0]), 'b')
  const next = pid()
  assert.notEqual(next, live)
  client.close()
  assert.deepEqual(children(), [])
  record(['recovery', live, next, failure])
  assert.equal(client.call(...methods[0]), 'b')
  const idle = pid()
  await pause(2100)
  assert.deepEqual(children(), [])
  assert.deepEqual(['beforeExit', 'exit'].map(e => process.listenerCount(e)), before)
  record(['idle', idle])
  // Observe cleanup from inside the exiting process. Register the observer
  // after the bridge so it also sees the forced-exit cleanup.
  for (const mode of ['', 'process.exit(0)']) {
    const script = `
      const fs=require('node:fs')
      const api=require(${JSON.stringify(require.resolve('../../workspaces/arb-client.cjs'))})
      process.stdout.write(api.call(...${JSON.stringify(methods[0])}))
      process.on('exit', () => {
        const pids=(${children.toString()})()
        fs.writeSync(1, JSON.stringify(pids))
      })
      ${mode}
    `
    const result = spawnSync(process.execPath, ['--no-global-search-paths', '-e', script],
      { timeout: 10000, encoding: 'utf8', env: bridge.options().env })
    assert.ifError(result.error)
    assert.equal(result.status, 0)
    assert.equal(result.stderr, '')
    assert.equal(result.stdout, 'b[]')
    record([mode, result.stdout])
  }
  process.stdout.write(JSON.stringify({ direct: 0, protection }))
}

run().catch(error => { console.error(error); process.exitCode = 1 })
