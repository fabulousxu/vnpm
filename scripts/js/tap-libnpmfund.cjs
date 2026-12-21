'use strict'

const t = require('tap')
const { read, readTree, normalizeFunding, isValidFunding } = require('../vnpm-adapter/workspaces/libnpmfund')
const { apply } = require('../vnpm-adapter/workspaces/libnpmfund/lib/values.js')
const { materialize } = require('../vnpm-adapter/workspaces/libnpmfund/lib/tree.js')

t.test('typed errors, data sharing and options', async t => {
  await t.rejects(read(null), TypeError)
  await t.rejects(read({ lockfileVersion: Infinity }), TypeError)
  await t.rejects(read({ global: true, workspaces: ['bad'] }), /Cannot operate on workspaces/)
  await t.rejects(read({ filter: () => true }), { code: 'ENOTSUP' })
  await t.rejects(read({ root: {} }), { code: 'ENOTSUP' })
  const tree = { name: 'external', package: { funding: 'abc' } }
  t.same(await read({ actualTree: tree, cache: 'cache', registry: 'https://a.test/', packumentCache: {} }),
    { name: 'external', length: 0, funding: { url: 'abc' }, dependencies: {} })
  t.same(readTree(null), { name: null, length: 0, dependencies: {} })
  t.same(readTree({ name: 'no-graph' }, { workspaces: ['x'] }),
    { name: 'no-graph', length: 0, dependencies: {} })
  const sparse = new Array(2)
  sparse[1] = 'abc'
  const result = normalizeFunding(sparse)
  t.notOk(0 in result)
  t.same(result[1], { url: 'abc' })
  t.equal(normalizeFunding(false), undefined)
  t.equal(isValidFunding([['https://a.test/']]), false)
  t.same(normalizeFunding([['https://a.test/']]), [['https://a.test/']])
  t.equal(apply([], 'hole'), undefined)
  t.throws(() => apply([], 'unknown'), /Invalid funding operation/)
  t.throws(() => materialize({ tree, rows: [{ pkg: tree.package }] },
    [0, 'name', [false, null], [{ fake: '2' }], []]), /Invalid dependency reference/)
})

t.test('extra children, workspaces and errors', async t => {
  const path = t.testdir({
    'package.json': JSON.stringify({ name: 'demo', workspaces: ['lib/*'] }),
    lib: { ws: { 'package.json': '{"name":"ws","funding":"https://a.test/"}' } },
    node_modules: {
      ws: t.fixture('symlink', '../lib/ws'),
      other: { 'package.json': '{"name":"other","funding":"https://b.test/"}' },
      '.package-lock.json': '{',
    },
  })
  const opts = { path, installStrategy: 'linked', workspaces: ['absent', 'ws'] }
  const result = await read(opts)
  t.equal(result.length, 1)
  t.equal(result.dependencies.ws.funding.url, 'https://a.test/')
  const detached = { name: 'demo', realpath: path, inventory: new Map(), workspaces: new Map([['x', path]]) }
  t.equal(readTree(detached, { workspaces: ['x'] }).length, 0)
  await t.rejects(read({ path: path + '/missing' }), { code: 'ENOENT' })
  const cwd = process.cwd()
  try {
    process.chdir(path)
    t.equal((await read()).name, 'demo')
  } finally {
    process.chdir(cwd)
  }
})
