'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const { open } = require('node:fs/promises')
const inject = require('./fixtures/vnpm-inject.cjs')
const prepare = require('../vnpm-adapter/workspaces/exec-cache.cjs')
const { call } = require('../vnpm-adapter/workspaces/bridge.cjs')
const { settings, reader, run } = require('../vnpm-adapter/workspaces/exec-transport.cjs')
const Arborist = require('../vnpm-adapter/workspaces/exec-arborist.cjs')
const { transaction } = require('../vnpm-adapter/workspaces/exec-install.cjs')
const nock = require('nock')
nock.disableNetConnect()

t.test('snapshot and identity guard the final npx record', async t => {
  const root = t.testdir({})
  const slot = await prepare(root, ['p'])
  const file = join(slot.path, 'package.json')
  const unsafe = { code: 'EUNSAFECACHE' }
  const stale = { code: 'ESTALE' }
  await t.rejects(slot.save(), { code: 'ENOENT', message: /Could not read/ })
  fs.writeFileSync(file, '{')
  await t.rejects(slot.save(), { code: 'EJSONPARSE', message: /Invalid package.json/ })
  fs.writeFileSync(file, '{}')
  const under = async replacements => {
    const load = inject('exec-cache.cjs', replacements)
    return load(root, ['p'])
  }

  // Race the read itself, while the same open handle remains pinned.
  const race = await under({ 'node:fs/promises': { open: async (...args) => {
    const handle = await open(...args)
    return {
      stat: () => handle.stat({ bigint: true }),
      readFile: async encoding => {
        const value = await handle.readFile(encoding)
        fs.utimesSync(file, 100, 100)
        return value
      },
      close: () => handle.close(),
    }
  } } })
  await t.rejects(race.save(), stale)
  const linked = await under({ 'node:fs/promises': { open: async (...args) => {
    const handle = await open(...args)
    fs.linkSync(file, join(root, 'other'))
    return handle
  } } })
  await t.rejects(linked.save(), unsafe)
  fs.unlinkSync(join(root, 'other'))
  const unchecked = inject('exec-cache.cjs', { 'bridge.cjs': { call: async () => file } })
  await t.rejects(unchecked(root, ['p']), unsafe)
  let reads = 0
  const moved = await under({ 'bridge.cjs': { call: async () => reads++ ? root : slot.path } })
  await t.rejects(moved.check(), stale)
  for (const code of ['EAPIPROCESS', 'EJSONPARSE']) {
    const load = await under({ 'bridge.cjs': { call: async (method, args) => {
      if (method === 'exec.record') {
        throw Object.assign(new Error('protocol error'), { code })
      }
      return call(method, args)
    } } })
    await t.rejects(load.save(), { code, message: 'protocol error' })
  }
  await slot.save()
  const after = fs.statSync(file, { bigint: true })
  await slot.save()
  t.equal(after.ino, fs.statSync(file, { bigint: true }).ino)
  fs.renameSync(slot.path, slot.path + '-old')
  fs.mkdirSync(slot.path)
  await t.rejects(slot.check(), stale)
  t.equal(fs.readdirSync(slot.path).length, 0)
})

t.test('scoped reads do not carry a private header outside the registry', async t => {
  const server = nock('https://registry.test')
  t.teardown(() => server.done())
  const base = 'https://registry.test/r/'
  const opts = { registry: base, '@s:registry': base, '@x:registry': null, '@x:other': 'v',
    userAgent: 'check', headers: { 'x-private': 'secret' }, allowScripts: { a: true, b: false, c: 'on' } }
  const policy = settings(opts)
  t.same(policy.allowScripts, { a: true, b: false })
  t.same(policy.registries, { '@s:registry': base })
  t.equal(settings({}).registry, 'https://registry.npmjs.org/')
  for (const registry of ['file:///a', 'http://x:y@invalid/', base + '?', base + '#', base + '?a=1', base + '#a']) {
    t.throws(() => settings({ registry }), { code: 'ERR_INVALID_URL' })
  }
  await t.rejects(reader(opts, { offline: true })(base, base, {}), { code: 'ENOTCACHED' })
  const load = reader(opts, policy)
  await t.rejects(load(base, 'https://untrusted.test/', {}), { code: 'EAPIPROTOCOL' })
  server.get('/outside').twice().matchHeader('x-private', v => !v).reply(200, 'body', { 'set-cookie': 'secret' })
  for (const scope of [base, null]) {
    const reply = await load('https://registry.test/outside', scope,
      { 'pacote-version': '22.0.1', 'pacote-req-type': 'tarball' })
    t.equal(reply.body.toString(), 'body')
    t.notOk(JSON.stringify(reply.headers).includes('secret'))
  }
})

t.test('job errors and child statuses remain distinct', async t => {
  const root = t.testdir({})
  const slot = await prepare(root, ['p'])
  const other = new Arborist({ path: root })
  await t.rejects(other[transaction](slot, ['p'], t.fail), { code: 'EUNSAFECACHE' })
  await t.rejects(run('wrong', slot, ['p'], {}), { code: 'EAPIMETHOD' })
  for (const extra of [{}, { childCode: null }, { childCode: 41 }]) {
    const error = Object.assign(new Error('failed'), { code: 'EAPISCRIPT', ...extra })
    const service = inject('exec-transport.cjs', { 'channel.cjs': { session: async () => { throw error } } })
    await t.rejects(service.run('exec.reify', slot, ['p'], {}), e => e === error)
    t.equal(error.code, Object.hasOwn(extra, 'childCode') ? extra.childCode : 'EAPISCRIPT')
    t.notOk(Object.hasOwn(error, 'childCode'))
  }
})
