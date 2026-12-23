'use strict'

const t = require('tap')
const { join } = require('node:path')
const read = require('../vnpm-adapter/workspaces/arborist/lib/install-scripts.js')

t.test('inventory metadata, package manifests and fallback labels', async t => {
  t.equal(read.getInstallScripts, read)
  const cwd = t.testdir({
    valid: { 'binding.gyp': '', 'package.json': JSON.stringify({ version: '1.0.0' }) },
    wrong: { 'binding.gyp': '', 'package.json': JSON.stringify({ version: '0.1.0' }) },
    invalid: { 'binding.gyp': '', 'package.json': '{' },
    missing: { 'binding.gyp': '' },
    hydrated: { 'package.json': '\uFEFF' + JSON.stringify({
      scripts: { preinstall: 1, postinstall: 'text', prepare: 'prepare text' },
    }) },
    empty: { 'package.json': 'null' },
    number: { 'package.json': '42' },
    array: { 'package.json': '[]' },
  })
  const pkg = Object.freeze({ version: '1.0.0' })
  const from = (name, extra) => read({ package: pkg, path: join(cwd, name), ...extra })
  t.strictSame(await from('valid'), { install: 'node-gyp rebuild' })
  t.strictSame(await from('wrong'), {})
  t.strictSame(await from('invalid'), { install: 'node-gyp rebuild' })
  t.strictSame(await from('missing'), {})
  t.strictSame(await from('hydrated', { hasInstallScript: true, resolved: 'file:local' }),
    { postinstall: 'text', prepare: 'prepare text' })
  for (const name of ['empty', 'number', 'array']) {
    t.strictSame(await from(name, { hasInstallScript: true }), { install: '(install scripts present)' })
  }
  t.strictSame(await read({ path: cwd }), {})
  t.strictSame(await read({ path: cwd, package: { scripts: { prepare: 'prepare' } } }), {})
  t.strictSame(pkg, { version: '1.0.0' })
})

t.test('fresh modules share only the pure channel', async t => {
  const client = require('../vnpm-adapter/workspaces/arb-script-client.cjs')
  const inject = require('./fixtures/vnpm-inject.cjs')
  const listeners = () => ['beforeExit', 'exit'].map(name => process.listenerCount(name))
  client.close()
  const base = listeners()
  for (let i = 0; i < 24; i++) {
    const next = inject('arb-script-client.cjs', {})
    t.equal(next, client)
    const spec = i % 2 ? 'file:local' : 'https://host/x/-/x-1'
    t.equal(next.call('arb.installScripts', spec), !!(i % 2))
  }
  t.strictSame(listeners(), base.map(n => n + 1))
  client.close()
  t.strictSame(listeners(), base)
})
