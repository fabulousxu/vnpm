'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const read = require('../../workspaces/arb-report-request.cjs')
const populate = require('../../workspaces/arb-report-graph.cjs')
const current = require('../../workspaces/arborist/lib/audit-report.js')
let response
const request = async () => ({ json: async () => response })
const original = require('./arb-report-source.cjs')(request)

const trial = (mask, spec, fault) => async (Api, trace) => {
  const nodes = []
  const add = (name, location = name, version = '1.0.0') => {
    const n = { name, packageName: name, location, version, package: { version }, edgesIn: new Set(),
      shouldOmit: omit => omit.has('dev') && name === 'c' }
    nodes.push(n)
    return n
  }
  const root = add('root', '')
  root.isRoot = root.isTop = root.isProjectRoot = true
  const a = add('a')
  const b = add('b')
  const c = add('c')
  const dup = add('a', 'sub/node_modules/a', mask & 1 ? '2.0.0' : '1.0.0')
  const edge = (node, from, spec) => node.edgesIn.add({ from, spec })
  edge(a, b, '^1')
  edge(a, c, '^1')
  edge(dup, b, '2.x')
  edge(b, root, spec)
  edge(c, root, '*')
  if (mask & 2) {
    edge(b, a, '1.0.0')
  }
  if (mask & 4) {
    edge(a, root, spec)
    edge(dup, root, spec)
  }
  const data = { a: [{ id: 1 }, { id: 2 }, { id: 3 }, { id: 4 }], skipped: [{ id: 5 }] }
  if (mask & 8) {
    data.b = [{ id: 6 }]
  }
  response = data
  const inventory = {
    size: nodes.length, values: () => nodes.values(),
    query: (key, name) => {
      trace.push(['query', key, name])
      return nodes.filter(n => n[key] === name)
    },
  }
  const options = { omit: mask & 16 ? ['dev'] : [], filterSet: mask & 32 ? new Set([a, b, c]) : undefined }
  const report = new Api({ inventory }, options)
  const queue = new Map()
  const issue = (name, id, direct, dep) => {
    const match = id === 4 ? '3.0.0' : id === 3 ? '2.0.0' : '1.0.0'
    const list = ['1.0.0', '1.0.1', '2.0.0']
    const packument = { name, 'dist-tags': { latest: '2.0.0' },
      versions: Object.fromEntries(list.map(version => [version, { name, version }])) }
    return {
      name, source: id, type: direct ? 'advisory' : 'metavuln', dependency: dep,
      severity: id === 4 ? 'critical' : id === 2 ? 'moderate' : 'low',
      range: match, packument, versions: list,
      testVersion (version, current) {
        trace.push(['test', name, dep, id, version, current])
        return version === match && current !== '2.x' && name !== 'root'
      },
    }
  }
  const calc = async (name, source) => {
    const direct = Object.hasOwn(source, 'id')
    const dep = direct ? name : source.name
    const id = direct ? source.id : 7
    const key = [name, dep, id].join(':')
    trace.push(['calculate', key])
    if (fault === key) {
      throw new Error('calculation failed for ' + key)
    }
    if (!queue.has(key)) {
      queue.set(key, issue(name, id, direct, dep))
    }
    if ((name === 'b') === !!(mask & 64)) {
      await Promise.resolve()
    }
    trace.push(['ready', key])
    return queue.get(key)
  }
  report.calculator = { calculate: calc }
  report.prepareBulkData = () => ({ a: ['1.0.0'] })
  const timer = (...args) => trace.push(args)
  process.on('time', timer)
  try {
    const value = Api === original ? await report.run() : await read(report, populate, request)
    assert.equal(report, value)
    assert.equal(report.report, response)
    assert.equal(report.has('skipped'), false)
    assert.equal(report.has('c'), !(mask & 16))
    assert.equal(report.get('a').severity, 'moderate')
    assert.equal(report.get('a').nodes.has(dup), !(mask & 32))
    for (const [name, item] of report) {
      assert.equal(item.topNodes.size !== 0, report.topVulns.get(name) === item)
      for (const via of item.via) {
        assert(via.effects.has(item))
      }
    }
    return [JSON.stringify(report), JSON.stringify(report)]
  } finally {
    process.off('time', timer)
    trace.push(['top', [...report.topVulns.keys()]])
    for (const [name, item] of report) {
      const names = entries => [...entries].map(row => row.name)
      trace.push([name, item.fixAvailable, names(item.via), names(item.effects), names(item.topNodes),
        [...item.nodes].map(node => node.location), [...item.advisories].map(entry => entry.source)])
    }
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; ++mask) {
    for (const spec of ['^1', '1.0.0', 'file:../local']) {
      const { state } = await compare(trial(mask, spec))
      assert(!state.error)
    }
  }
  for (const key of ['a:a:1', 'b:a:7', 'c:a:7']) {
    for (const mask of [0, 64]) {
      const { state } = await compare(trial(mask, '^1', key))
      assert.equal(state.error.message, 'calculation failed for ' + key)
    }
  }
  for (const invalid of [true, false, {}, 0, [], ['demo'], ['a', 1]]) {
    const { state } = await protect(() => call('arb.reportGraph', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-graph', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
