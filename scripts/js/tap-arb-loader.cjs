'use strict'

const t = require('tap')
const { fstatSync, writeFileSync } = require('node:fs')
const { join } = require('node:path')
const inject = require('./fixtures/vnpm-inject.cjs')
const Extension = require('../vnpm-adapter/workspaces/arborist/lib/npm-extension.js')
const { read } = require('../vnpm-adapter/workspaces/arb-discovery.cjs')
const { header, decode, capacity } = require('../vnpm-adapter/workspaces/frame.cjs')
const protocol = { code: 'EAPIPROTOCOL' }
const stale = { code: 'ESTALE' }

t.test('synchronous binary frame boundaries and failed workers', async t => {
  t.throws(() => header(0, capacity + 1), { code: 'EAPISIZE' })
  t.throws(() => header(2 ** 26 + 1, 0), { code: 'EAPISIZE' })
  for (const out of [Buffer.alloc(0), header(0, 1), Buffer.from('ffffffff00000000', 'hex'),
    Buffer.from('00000000ffffffff', 'hex')]) {
    t.throws(() => decode(out), protocol)
  }
  const wrong = body => {
    const message = Buffer.from(JSON.stringify(['vnpm/1', true, body ? 'sha512-tag' : null]))
    return Buffer.concat([header(message.length, body), message, Buffer.alloc(body)])
  }
  for (const [reply, failure] of [
    [{ error: new Error('gone') }, { message: 'gone' }],
    [{ status: 2 }, { code: 'EAPIPROCESS' }],
    [{ status: 0, stderr: 'unexpected' }, { code: 'EAPIPROCESS' }],
    [{ status: 0, stderr: '', stdout: wrong(0) }, protocol],
    [{ status: 0, stderr: '', stdout: wrong(1) }, protocol],
  ]) {
    const { hashFile } = inject('arb-hash.cjs', { 'node:child_process': { spawnSync: () => reply } })
    t.throws(() => hashFile('mjs', Buffer.alloc(0)), failure)
  }
})

t.test('descriptor safety in project discovery', async t => {
  const root = t.testdir({ 'x.cjs': 'text', 'hard.cjs': t.fixture('link', 'x.cjs'),
    'ref.cjs': t.fixture('symlink', 'x.cjs'), 'one.cjs': 'x', 'sub.mjs': {} })
  t.notOk(Extension.hasExtensionFile(root))
  for (const name of ['hard.cjs', 'ref.cjs', 'x.cjs/sub.mjs']) {
    t.throws(() => read(join(root, name)), { code: 'EUNSAFEFILE' })
  }
  const src = join(root, 'one.cjs')
  t.throws(() => inject('arb-discovery.cjs', { 'node:fs': { readSync: () => 0 } }).read(src), stale)
  let serial = 0n
  const stat = (...args) => Object.assign(fstatSync(...args), { ctimeNs: ++serial })
  t.throws(() => inject('arb-discovery.cjs', { 'node:fs': { fstatSync: stat } }).read(src), stale)
  const fake = new Extension()
  fake.present = true
  await t.rejects(fake.load(), stale)
  const extension = new Extension({ root, extensionFile: 'one.cjs' })
  writeFileSync(src, 'throw new Error("changed")')
  await t.rejects(extension.load(), stale)
  require('node:fs').unlinkSync(src)
  await t.rejects(extension.load(), stale)
})

t.test('relative imports, log events, shape errors and memoization', async t => {
  const root = t.testdir({
    '.npm-extension.cjs': `
      const x = require('./sibling.cjs')
      exports.transformManifest = (pkg, context) => {
        context.log(pkg.name)
        return { dependencies: { pkg: x }, peerDependenciesMeta: { p: { optional: true } } }
      }`,
    'sibling.cjs': 'module.exports = "^1"',
    'empty.cjs': 'module.exports = null',
    'bad.cjs': 'exports.transformManifest = () => ({ dependencies: [] })',
  })
  t.ok(Extension.hasExtensionFile(root))
  const instance = new Extension({ root })
  await instance.load()
  const logs = []
  const collect = (...args) => logs.push(args)
  process.on('log', collect)
  try {
    for (const memoize of [false, true, false]) {
      const result = instance.apply({ name: 'x', _resolved: 'file:x' }, { memoize })
      t.equal(result.pkg.dependencies.pkg, '^1')
    }
  } finally {
    process.off('log', collect)
  }
  t.strictSame(logs, Array(2).fill(['silly', 'npm-extension', 'x']))
  await t.rejects(new Extension({ root, extensionFile: 'empty.cjs' }).load(), { code: 'ENPMEXTENSIONSHAPE' })
  const bad = new Extension({ root, extensionFile: 'bad.cjs' })
  await bad.load()
  t.throws(() => bad.apply({ name: 'p' }), { code: 'ENPMEXTENSIONVALUE', field: 'dependencies' })
})

t.test('an absent constructor argument and a separate ESM dependency', async t => {
  const { initialize } = require('../vnpm-adapter/workspaces/arb-loader.cjs')
  const blank = {}
  initialize(blank)
  t.strictSame(blank, { root: undefined, path: null, format: null, hash: null, present: false })
  const root = t.testdir({
    '.npm-extension.mjs': `import { version } from './version.mjs'
       export const transformManifest = () => ({ peerDependencies: { x: version } })`,
    'version.mjs': 'export const version = "~4"',
  })
  const instance = new Extension({ root })
  await instance.load()
  t.equal(instance.apply({ name: 'x' }).pkg.peerDependencies.x, '~4')
})
