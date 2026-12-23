'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const read = require('../../workspaces/arb-report-request.cjs')
const choice = require('../../workspaces/arb-report-choice.cjs')
const Item = require('../../workspaces/arborist/lib/vuln.js')
const current = require('../../workspaces/arborist/lib/audit-report.js')
const request = async () => ({ json: async () => ({ demo: [{ id: 17 }] }) })
const original = require('./arb-report-source.cjs')(request)

const versions = ['1.0.0', '1.0.1', '1.2.0', '2.0.0', '2.0.1-rc.0']
const published = ['2018-01-01', '2019-01-01', '2020-01-01', '2021-01-01', '2021-02-01']
const specs = ['*', '^1', '1.0.0', '~1.0', 'npm:demo@^1', 'npm:demo@1.0.0',
  'file:../demo', 'latest', '^1.2', '1.0.0 || 2.0.0', '<=1.0.0']
const ranges = ['1.0.0', '<1.2.0', '<=1.2.0', '*']
const dates = [undefined, '2017-01-01', '2018-10-01', '2020-10-01', '2023-01-01']

const trial = (mask, spec, range, date) => async (Api, trace) => {
  const before = date ? new Date(date) : undefined
  const options = { before, minReleaseAgeExclude: mask & 1 ? ['demo'] : ['other'] }
  const available = mask & 2 ? versions.slice(0, 3) : versions.slice()
  const doc = {
    name: 'demo', 'dist-tags': { latest: available.includes('2.0.0') ? '2.0.0' : '1.2.0' },
    versions: Object.fromEntries(available.map(version => [version, { name: 'demo', version, bin: 'cli' }])),
    time: Object.fromEntries(available.map((v, i) => [v, published[i]])),
  }
  if (mask & 4) {
    delete doc.time
  }
  const parent = { isTop: true, isProjectRoot: true }
  const node = { version: '1.0.0', edgesIn: new Set([{ from: parent, spec }]), location: 'node_modules/demo' }
  const tree = { inventory: { size: 2, query: () => [node] } }
  const report = new Api(tree, options)
  report.prepareBulkData = () => ({ demo: ['1.0.0'] })
  const advisory = { name: 'demo', range, severity: 'low', packument: doc, versions: available,
    testVersion: v => v === '1.0.0' }
  const assemble = async report => {
    const item = new Item({ name: 'demo', advisory })
    item.nodes.add(node)
    Map.prototype.set.call(report, item.name, item)
    item.fixAvailable = choice.fix(item, spec, options)
    if (item.fixAvailable === true) {
      item.fixBlockedByReleaseAge = choice.window(item, spec, options)
    } else {
      report.topVulns.set(item.name, item)
      item.topNodes.add(parent)
    }
  }
  try {
    if (Api === original) {
      report.calculator.calculate = async () => advisory
      await report.run()
    } else {
      await read(report, assemble, request)
    }
    const item = report.get('demo')
    assert.equal(item.packument, doc)
    assert.equal(item.topNodes.has(parent), item.fixAvailable !== true)
    assert.equal(report.topVulns.get('demo') === item, item.fixAvailable !== true)
    if (item.fixBlockedByReleaseAge) {
      assert.equal(item.fixBlockedByReleaseAge.before, before)
    }
    trace.push([item.fixAvailable, item.fixBlockedByReleaseAge, item.range, JSON.stringify(item)])
    return [item.fixAvailable, item.fixBlockedByReleaseAge]
  } finally {
    trace.push(doc)
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 8; ++mask) {
    for (const spec of specs) {
      for (const range of ranges) {
        for (const date of dates) {
          const { state } = await compare(trial(mask, spec, range, date))
          assert(!state.error)
        }
      }
    }
  }
  for (const invalid of [true, false, {}, 0, [], ['window'], ['unknown', {}, '*', '*', {}],
    ['force', {}, true, '*', {}]]) {
    const { state } = await protect(() => call('arb.reportChoice', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-choice', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
