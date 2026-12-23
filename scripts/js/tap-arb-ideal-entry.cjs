'use strict'

const t = require('tap')
const fs = require('node:fs')
const { join } = require('node:path')
const nock = require('nock')
const inject = require('./fixtures/vnpm-inject.cjs')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
const root = { name: 'project', version: '1.0.0' }
const opts = { ignoreScripts: true, ignoreExtension: true, retry: { retries: 0 } }
nock.disableNetConnect()

t.test('public builder publishes a stable tree and keeps explicit requests private', async t => {
  const local = { name: 'local', version: '1.0.0' }
  const path = t.testdir({
    'package.json': JSON.stringify(root), local: { 'package.json': JSON.stringify(local) },
  })
  const arb = new Arborist({ path, ...opts, offline: true })
  const from = process.cwd()
  const elsewhere = new Arborist({ path, ...opts, offline: true })
  await t.rejects(elsewhere.buildIdealTree({ add: ['file:./local'] }),
    { code: 'ENOENT', path: join(from, 'local/package.json') })
  let tree
  process.chdir(path)
  try {
    tree = await arb.buildIdealTree({ add: ['file:./local'] })
  } finally {
    process.chdir(from)
  }
  t.equal(tree, arb.idealTree)
  t.equal(tree.children.get('local').target.package.name, 'local')
  t.equal(arb.explicitRequests.size, 1)
  const [edge] = arb.explicitRequests
  t.equal(edge, tree.edgesOut.get('local'))
  arb.explicitRequests.clear()
  t.ok(arb.explicitRequests.has(edge))
  t.equal(await arb.buildIdealTree(), tree)
  t.same(fs.readdirSync(path).sort(), ['local', 'package.json'])
  t.same(JSON.parse(fs.readFileSync(join(path, 'package.json'))), root)
  const other = new Arborist({ path, ...opts, offline: true })
  t.not(await other.buildIdealTree(), tree)
  t.equal(other.idealTree.children.size, 0)
})

t.test('complete tree opens a registry bundle with its own integrity', async t => {
  const name = 'bundle'
  const version = '1.0.0'
  const pkg = { name, version, dependencies: { child: '1' }, bundleDependencies: ['child'] }
  const path = t.testdir({
    'package.json': JSON.stringify({ ...root, dependencies: { [name]: '1' } }),
    source: { 'package.json': JSON.stringify(pkg), node_modules: {
      child: { 'package.json': JSON.stringify({ name: 'child', version }) },
    } },
  })
  const bytes = await pack(join(path, 'source'), opts)
  const site = 'https://registry.test'
  const registry = site + '/'
  const dist = { tarball: registry + 'bundle/-/bundle-1.0.0.tgz', integrity: bytes.integrity }
  const mock = nock(site)
  t.teardown(() => mock.done())
  mock.get('/bundle').reply(200, { name, 'dist-tags': { latest: version },
    versions: { [version]: { ...pkg, dist } } })
  mock.get('/bundle/-/bundle-1.0.0.tgz').reply(200, bytes)
  const cache = join(path, 'cache')
  const arb = new Arborist({ path, ...opts, cache, registry, allowRemote: 'none' })
  const tree = await arb.buildIdealTree({ complete: true })
  const bundle = tree.children.get(name)
  t.equal(bundle.integrity, bytes.integrity)
  t.equal(bundle.resolved, dist.tarball)
  const child = bundle.children.get('child')
  t.equal(child.version, version)
  t.equal(child.inBundle, true)
  t.equal(tree.inventory.get('node_modules/bundle/node_modules/child'), child)
  t.same(fs.readdirSync(join(cache, 'tmp')), [])
  t.notOk(fs.existsSync(join(path, 'node_modules')))
})

t.test('a failure after initialization closes the tracker and retains the published root', async t => {
  const path = t.testdir({ 'package.json': JSON.stringify({ ...root, engines: { node: '0' } }) })
  const arb = new Arborist({ path, ...opts, engineStrict: true, offline: true })
  const phases = []
  const clock = (event, key) => {
    if (key === 'idealTree') {
      phases.push(event)
    }
  }
  process.on('time', clock)
  try {
    await t.rejects(arb.buildIdealTree(), { code: 'EBADENGINE' })
    t.ok(arb.idealTree)
    t.equal(await arb.buildIdealTree(), arb.idealTree)
  } finally {
    process.off('time', clock)
  }
  t.same(phases, ['start', 'end'])
  arb.addTracker('idealTree')
  arb.finishTracker('idealTree')
  const broken = inject('arb-ideal-entry.cjs', {
    'arb-client.cjs': { call: () => ({ tracker: 'idealTree', commands: ['unexpected'] }) },
  })
  const other = new Arborist({ path, ...opts })
  await t.rejects(broken.run(other, broken.create({}), {}), { code: 'EAPIPROTOCOL' })
  other.addTracker('idealTree')
  other.finishTracker('idealTree')
})

t.test('per-build sessions are lazy, nested, independent and always closed', async t => {
  const { call, scoped } = require('../vnpm-adapter/workspaces/bridge.cjs')
  const sample = ['arb.paths', ['relative', '/a', '/a/b']]
  const released = []
  let count = 0
  const session = inject('arb-ideal-session.cjs', {
    'calls.cjs': {
      open () {
        const id = ++count
        return {
          async call (name, data) {
            t.notOk(released.includes(id))
            return [id, name, data]
          },
          async close () { released.push(id) },
        }
      },
    },
  })
  t.equal(await session(() => 7), 7)
  t.equal(count, 0)
  const delayed = Promise.withResolvers()
  let pending
  await session(async () => {
    t.same(await call('one', 1), [1, 'one', 1])
    const inner = await Promise.all([session(() => call('a', 2)), session(() => call('b', 3))])
    t.same(inner, [[2, 'a', 2], [3, 'b', 3]])
    t.same(released, [2, 3])
    t.same(await call('again', 4), [1, 'again', 4])
    pending = delayed.promise.then(() => call(...sample))
  })
  t.same(released, [2, 3, 1])
  delayed.resolve()
  t.equal(await pending, 'b')
  t.equal(scoped.getStore(), undefined)
  const reason = new Error('stopped')
  t.equal(await session(async () => {
    await call('start', null)
    throw reason
  }).catch(error => error), reason)
  t.same(released, [2, 3, 1, 4])
  const failed = inject('arb-ideal-session.cjs', {
    'calls.cjs': { open: () => ({ call: async () => 1, close: async () => { throw reason } }) },
  })
  t.equal(await failed(() => call('x', 5)).catch(error => error), reason)
})
