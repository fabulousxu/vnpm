'use strict'

// Exercise the actual socket protocol, including malformed clients.
// The application result of every successful exchange is compared with
// the original one-shot transport, including rejected promises.
const assert = require('node:assert/strict')
const { once } = require('node:events')
const { appendFileSync } = require('node:fs')
const { spawn } = require('node:child_process')
const { networkInterfaces } = require('node:os')
const { setImmediate: tick } = require('node:timers/promises')
const { binary, call, options, request, scoped } = require('../../workspaces/bridge.cjs')
const { header } = require('../../workspaces/binary.cjs')
const { reader, send } = require('../../workspaces/channel.cjs')
const { open, invoke } = require('../../workspaces/calls.cjs')
let protection = 0
const log = data => {
  appendFileSync('exec-calls.jsonl', JSON.stringify({ original: false, data }) + '\n')
  protection++
}
const settle = async promise => {
  try {
    return ['success', await promise]
  } catch (error) {
    return ['failure', error.name, error.message, error.code, Object.entries(error)]
  }
}

const check = async () => {
  assert.deepStrictEqual(Object.keys(networkInterfaces()), ['lo'])
  const methods = [
    ['exec.ciKeys', null], ['exec.ci', [[], false, '']], ['exec.ci', null], ['absent', { a: 1 }],
    ['exec.confirm', [['p@1.0.0'], null, false, false]], ['exec.lockStart', null],
    ['exec.find', null], ['exec.initial', ['', ['cli', 'two'], []]], ['exec.initial', ['echo', [], []]],
    ['exec.request', ['/home','/home','/home','foo@1.0.0']], ['exec.reply', 'no'],
    ['fund.isValidFunding', 'https://example.test/' + 'a'.repeat(180000)],
    ['exec.ci', [['GITHUB_ACTIONS'], false, '']], ['exec.ci', [[], true, 'ci']],
  ]
  const onceOnly = []
  for (const [method, value] of methods) {
    onceOnly.push(await settle(call(method, value)))
  }
  await Promise.all([0, 1, 2].map(offset => invoke(async () => {
    const own = scoped.getStore()
    for (let i = 0; i < 4; i++) {
      const values = await Promise.all(methods.map(([m, a]) => settle(call(m, a))))
      assert.deepStrictEqual(values, onceOnly)
      log({ offset, i, values })
      const result = await invoke(async () => {
        assert.notEqual(scoped.getStore(), own)
        return call('exec.lockStart', null)
      })
      assert.equal(own, scoped.getStore())
      assert.deepStrictEqual(result, onceOnly[5][1])
    }
  })))
  assert.equal(scoped.getStore(), undefined)
  const client = open()
  const a = ['package']
  const p = client.call('exec.initial', ['', a, []])
  a[0] = 'somewhere'
  assert.deepStrictEqual(await p, await call('exec.initial', ['', ['package'], []]))
  const cycle = {}
  cycle.self = cycle
  await assert.rejects(client.call('cycle', cycle), TypeError)
  assert.deepStrictEqual(await client.call('exec.lockStart', null), onceOnly[5][1])
  await client.close()
  await assert.rejects(client.call('exec.lockStart', null), { code: 'EAPIPROCESS' })
  log('mutation, lost JSON and close')
  const failed = new Error('expected callback failure')
  await assert.rejects(invoke(() => { throw failed }), err => err === failed)
  log('callback failure')

  for (const [tag, data] of [
    ['close', '0'], ['close', 1], ['close', '01'], ['call', ['1', 'unknown']], ['call', ['0', 'unknown', {}]],
    ['call', ['2', 'unknown', {}]], ['call', ['1', 3, null]], ['call', null], ['invalid', 1],
    ['call', ['1', 'exec.lockStart', null, null]], ['body', null], ['partial', null],
  ]) {
    const child = spawn(binary, ['--calls'], { ...options(), stdio: ['ignore', 'pipe', 'pipe', 'pipe'] })
    const closed = once(child, 'close')
    const socket = child.stdio[3]
    const live = reader(socket)
    const raw = request('call', ['0', 'exec.lockStart', null])
    for (const byte of Buffer.concat([header(raw.length, 0), raw])) {
      socket.write(Buffer.from([byte]))
      await tick()
    }
    assert.deepStrictEqual(await live.next(), ['0', ['vnpm/1', true, onceOnly[5][1]]])
    if (tag === 'body') {
      socket.write(header(0, 1))
    } else if (tag === 'partial') {
      socket.write(header(0, 0).subarray(0, 3))
    } else {
      await send(socket, tag, data)
    }
    socket.end()
    await assert.rejects(live.next(), { code: 'EAPIPROTOCOL' })
    await live.end()
    assert.deepStrictEqual(await closed, [0, null])
    log({ tag, data })
  }
  console.log(JSON.stringify({ direct: 0, protection }))
}

check().catch(error => { console.error(error); process.exitCode = 1 })
