'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { run } = require('./arb-live.cjs')
const { reportFiles } = require('./arb-package-files.cjs')
let reply
const request = (path, options) => reply(path, options)
const original = require('./arb-report-source.cjs')(request)
const transport = require('../../workspaces/registry.cjs')
const send = transport.send
transport.send = request
const current = require('../../workspaces/arborist/lib/audit-report.js')
transport.send = send

const inventory = (mask, spec) => {
  const root = { packageName: 'project', version: '0.0.1', isRoot: true, isTop: true, isProjectRoot: true }
  const child = {
    location: 'node_modules/demo', version: '1.0.0', package: { version: '1.0.0' }, packageName: 'demo',
    edgesIn: new Set([{ from: root, spec }]), shouldOmit: values => values.has('dev'), dev: true,
  }
  const rows = mask & 8 ? [root] : [root, child]
  return {
    child, size: rows.length, values: () => rows.values(),
    query: (key, name) => name === undefined ? new Set(rows.map(r => r[key])) : rows.filter(r => r[key] === name),
  }
}

const testCase = (mask, spec, index) => async (Api, trace) => {
  const cache = resolve('project-' + index)
  const registry = 'https://local.invalid/'
  const doc = {
    name: 'demo', 'dist-tags': { latest: '2.0.0' },
    versions: { '1.0.0': { name: 'demo', version: '1.0.0' },
      '1.1.0': { name: 'demo', version: '1.1.0' }, '2.0.0': { name: 'demo', version: '2.0.0' } },
    time: { '1.0.0': '2018-01-01', '1.1.0': '2019-01-01', '2.0.0': '2020-01-01' },
  }
  const tree = { inventory: inventory(mask, spec) }
  const packumentCache = new Map([['full:' + registry + 'demo', doc]])
  const opts = {
    offline: !!(mask & 1), audit: !(mask & 2), omit: mask & 4 ? ['dev'] : [],
    before: mask & 16 ? new Date('2018-06-01') : undefined, registry, fullMetadata: true, cache, packumentCache,
  }
  const timer = (...event) => trace.push(['time', ...event])
  const body = { demo: [{ id: 123, title: 'example', url: 'https://example.invalid/',
    severity: 'low', vulnerable_versions: mask & 32 ? '1.x' : '1.0.0' }] }
  let calls = 0
  reply = async (path, options) => {
    trace.push([path, options.method, options.registry, options.body, options.gzip])
    calls++
    return { json: async () => body }
  }
  const start = Date.now()
  process.on('time', timer)
  try {
    const report = await Api.load(tree, opts)
    assert.equal(report.tree, tree)
    assert.equal(report.options, opts)
    assert.equal(report.calculator.options.packumentCache, packumentCache)
    trace.push([Object.keys(report), JSON.stringify(report), report.error, report.auditReportVersion])
    const active = !(mask & 15)
    assert.equal(calls, +active)
    assert.equal(report.isVulnerable(tree.inventory.child), active)
    if (active) {
      assert.equal(report.report, body)
      const item = report.get('demo')
      assert.equal(item.packument, doc)
      const [entry] = item.advisories
      assert.equal(body.demo[0].name, 'demo')
      trace.push([entry.updated, JSON.stringify(entry), [...report.topVulns.keys()],
        item.nodes.has(tree.inventory.child), item.fixBlockedByReleaseAge])
      const warm = await Api.load(tree, opts)
      assert.equal(calls, 2)
      assert.equal([...warm.get('demo').advisories][0].updated, false)
      trace.push(JSON.stringify(warm), reportFiles(cache, Api === original, index, start,
        'security-advisory:demo:' + entry.id))
    } else {
      assert(!fs.existsSync(cache))
    }
    opts.offline = true
    assert.equal(await report.run(), report)
    assert.equal(report.report, null)
    return [JSON.stringify(report), calls]
  } finally {
    process.off('time', timer)
    fs.rmSync(cache, { recursive: true, force: true })
  }
}

const tests = async compare => {
  let index = 0
  for (let mask = 0; mask < 64; ++mask) {
    for (const spec of ['*', '^1', '1.0.0', 'npm:demo@^1', 'file:../demo']) {
      const { state } = await compare(testCase(mask, spec, index++))
      assert(!state.error)
    }
  }
}

run('arb-report-load', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
