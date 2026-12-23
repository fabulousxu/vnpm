'use strict'

const t = require('tap')
const nock = require('nock')
const Report = require('../vnpm-adapter/workspaces/arborist/lib/audit-report.js')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')

nock.disableNetConnect()

t.test('default load, skip, then compute with the original tree and a warm document', async t => {
  const path = t.testdir()
  const registry = 'https://local.invalid/'
  const doc = { name: 'demo', versions: { '1.0.0': {}, '2.0.0': {} }, 'dist-tags': { latest: '2.0.0' } }
  const packumentCache = new Map([['full:' + registry + 'demo', doc]])
  const child = { pkg: { name: 'demo', version: '1.0.0' } }
  const tree = new Node({ path, pkg: { name: 'root', dependencies: { demo: '*' } }, children: [child] })
  const options = { cache: path, registry, packumentCache, fullMetadata: true, offline: true }
  const report = await Report.load(tree, options)
  t.equal(report.tree, tree)
  t.equal(report.size, 0)
  t.equal(report.report, null)
  const req = nock(registry).post('/-/npm/v1/security/advisories/bulk').reply(200, {
    demo: [{ id: 42, title: 'local', vulnerable_versions: '1.x', severity: 'low' }],
  })
  options.offline = false
  t.equal(await report.run(), report)
  req.done()
  const issue = report.get('demo')
  t.equal(issue.packument, doc)
  t.equal(issue.nodes.size, 1)
  t.ok(issue.nodes.has(tree.children.get('demo')))
  t.equal(issue.fixAvailable, true)
  t.equal(report.toJSON().metadata.vulnerabilities.low, 1)
})
