'use strict'

const t = require('tap')
const { open } = require('../vnpm-adapter/workspaces/calls.cjs')
const invalid = { code: 'EAPIPROTOCOL' }

t.test('exec synchronous projections cannot reach disk, locking or other workspaces', async t => {
  const pure = open('exec')
  try {
    for (const method of ['exec.manifest', 'exec.actual', 'exec.prepare', 'exec.lockCheck',
      'config.discover', 'arb.paths', 'exec.reify', 'exec.review']) {
      await t.rejects(pure.call(method, null), { code: 'EAPIMETHOD' })
    }
    const request = ['/cwd', '/home', '.', 'p@1.0.0']
    t.equal((await pure.call('exec.request', request))[1], 'p')
    await t.rejects(pure.call('exec.initial', null), { code: 'EAPIPROTOCOL' })
    t.strictSame(await pure.call('exec.initial', ['', [], []]), [true, false])
  } finally {
    await pure.close()
  }
})

t.test('tree construction keeps synchronous order and shares the pure session', async t => {
  const pure = require('../vnpm-adapter/workspaces/exec-pure.cjs')
  const actual = require('../vnpm-adapter/workspaces/exec-actual.cjs')
  const { callSync } = require('../vnpm-adapter/workspaces/bridge.cjs')
  const before = process.listenerCount('exit')
  await pure.invoke(async () => {
    for (const data of [{ heap: '1' }, { heap: '0', registry: 'test///', packumentCache: true },
      { heap: '1024', saveType: 'bad' }, { heap: '42', global: true, workspaces: ['w'] }]) {
      t.strictSame(pure.callSync('exec.options', data), callSync('arborist.prepare', data))
    }
    t.throws(() => pure.callSync('exec.options', {}), invalid)
    t.throws(() => pure.callSync('exec.options', { heap: '1', registry: true }), TypeError)
    const opts = { registry: 'test////', path: '.' }
    t.equal(actual.prepare(opts), process.cwd())
    t.equal(opts.registry, 'test/')
    t.equal(process.listenerCount('exit'), before + 1)
    t.throws(() => pure.callSync('arborist.prepare', null), { code: 'EAPIMETHOD' })
  })
  t.equal(process.listenerCount('exit'), before)
})
