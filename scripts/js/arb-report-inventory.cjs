'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist/lib/audit-report.js')

const membership = (mask, mode) => (Api, effects) => {
  const read = (key, value) => {
    effects.push(key)
    return value
  }
  const node = {
    get version () { return read('version', mask & 1 ? '1.0.0' : '') },
    get isRoot () { return read('root', !!(mask & 2)) },
    get isLink () { return read('link', !!(mask & 4)) },
    get linksIn () { return read('links', mask & 8 ? new Set([node]) : undefined) },
    shouldOmit (set) {
      effects.push([...set])
      return !!(mask & 16)
    },
  }
  const filterSet = [undefined, new Set(), new Set([node]), new Set([{}])][mode]
  const opts = { offline: true, filterSet, omit: mask & 32 ? ['dev', 'dev', 'peer'] : [] }
  const tree = {}
  const report = new Api(tree, opts)
  assert(report instanceof Map)
  assert.equal(report.options, opts)
  assert.equal(report.tree, tree)
  assert.equal(report.filterSet, filterSet)
  assert.equal(report.topVulns.size, 0)
  assert.equal(report.error, null)
  opts.omit.length = 0
  const answer = report.shouldAudit(node)
  assert.equal(answer, (mask & 15) === 1 && mode !== 3 && (mask & 48) !== 48)
  return answer
}

const sample = (mask, extra) => (Api, effects) => {
  const item = (packageName, version, flags) => ({
    packageName, version, dev: !!(flags & 1), optional: !!(flags & 2),
    peer: !!(flags & 4), peerOptional: !!(flags & 8), shouldOmit (omit) {
      effects.push(['omit', packageName, version, [...omit]])
      return this.dev && omit.has('dev')
    },
  })
  const numbers = ['2', '10', 'B', '@s/a', 'a', 'b']
  const data = extra ? [
    { ...item('root', '1', 0), isRoot: true },
    ...numbers.flatMap((name, i) => [item(name, '2', mask), item(name, '2', i), item(name, '1', i)]),
    item('custom', 1, mask), item('custom', '1', 0),
  ] : []
  const tree = { inventory: {
    get size () { effects.push('size'); return data.length },
    values () { effects.push('values'); return data.values() },
    query (key, name) {
      effects.push(['query', key, name])
      return name === undefined ? new Set(data.map(n => n[key])) : data.filter(n => n[key] === name)
    },
  } }
  const report = new Api(tree, { offline: true, omit: mask & 16 ? ['dev'] : [] })
  const payload = report.prepareBulkData()
  if (extra && !(mask & 16)) {
    assert.deepEqual(payload.a, ['2', '1'])
    assert.deepEqual(payload.custom, [1, '1'])
  }
  effects.push(payload, Object.keys(payload))
  if (mask & 32) {
    for (let i = 0; i < numbers.length; ++i) {
      const name = numbers[i]
      Map.prototype.set.call(report, name, {
        severity: ['info', 'low', 'moderate', 'high', 'critical'][i % 5],
        toJSON () { effects.push(['json', name]); return { name, i } },
        isVulnerable (node) { effects.push(['test', node === data[1]]); return node.optional },
      })
    }
  }
  for (const node of data) {
    effects.push(['match', report.isVulnerable(node)])
  }
  const output = report.toJSON()
  assert.equal(output.metadata.dependencies.total, data.length - 1)
  assert.equal(output.metadata.vulnerabilities.total, report.size)
  assert.equal(output.auditReportVersion, 2)
  effects.push(Object.keys(output.vulnerabilities), JSON.stringify(output))
  output.metadata.vulnerabilities.low++
  return JSON.stringify(report)
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 64; ++mask) {
    for (let mode = 0; mode < 4; ++mode) {
      const { state } = await compare(membership(mask, mode))
      assert(!state.error)
    }
    for (const extra of [false, true]) {
      const { state } = await compare(sample(mask, extra))
      assert(!state.error)
    }
  }
  const { state } = await compare(Api => new Api({}).set('test', {}))
  assert.equal(state.error.message, 'do not call AuditReport.set() directly')
  for (const bad of [[], false, {}, 0, ['counts', -1, []], ['counts', 0, [[true]]],
    ['counts', 1, [[true, true, true, 1]]], ['versions', ['1', null]]]) {
    const { state } = await protect(() => call('arb.reportInventory', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-inventory', 'audit-report', current, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
