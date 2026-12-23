'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist/lib/audit-report.js')
const read = require('../../workspaces/arb-report-request.cjs')

// Bind the same in-memory transport on both sides. The upstream module
// is loaded only from the exported reference, and no files are rewritten.
let transport
const mock = (...args) => transport(...args)
const original = require('./arb-report-source.cjs')(mock)

const trial = (mask, kind) => async (Api, trace) => {
  const options = { registry: 'https://default.invalid/', auditRegistry: mask & 1 ? 'https://test.invalid/' : '',
    method: 'GET', gzip: false, body: 'caller', audit: !(mask & 2), offline: !!(mask & 4) }
  const size = mask & 8 ? 1 : 2
  const tree = { inventory: { size } }
  const report = new Api(tree, options)
  const error = Object.assign(new Error('test failure'), { body: mask & 16 ? 'diagnostic' : undefined })
  const body = mask & 32 ? {} : { example: ['1.0.0'] }
  const reply = [null, false, {}, { example: [] }, [], 0][kind]
  const skip = options.offline || !options.audit || size === 1
  const sent = !skip && kind !== 6 && !(mask & 32)
  const calls = []
  report.prepareBulkData = () => {
    trace.push('prepare')
    if (kind === 6) {
      throw error
    }
    return body
  }
  transport = async (path, opts) => {
    calls.push([path, opts])
    trace.push(['send', path, Object.keys(opts), opts, opts.body === body, opts === options])
    if (kind === 7) {
      throw error
    }
    return {
      json: async () => {
        trace.push('parse')
        if (kind === 8) {
          throw error
        }
        return reply
      },
    }
  }
  const timer = (...event) => trace.push(['time', ...event])
  process.on('time', timer)
  try {
    const pending = Api === original ? report.run() : read(report, async data => {
      assert.equal(data, report)
      assert.equal(data.report, reply)
      assert(!Object.values(reply).flat().length)
    }, mock)
    assert(pending instanceof Promise)
    trace.push('pending')
    assert.equal(await pending, report)
    assert.equal(calls.length, sent ? 1 : 0)
    assert.equal(trace.includes('prepare'), !skip)
    if (sent) {
      const [path, opts] = calls[0]
      assert.equal(path, '/-/npm/v1/security/advisories/bulk')
      assert.equal(opts.method, 'POST')
      assert.equal(opts.gzip, true)
      assert.equal(opts.body, body)
      assert.equal(opts.registry, options.auditRegistry || options.registry)
    }
    assert.equal(report.error, (!skip && kind === 6) || (sent && kind >= 7) ? error : null)
    assert.equal(report.report, sent && kind < 6 ? reply : null)
    assert.equal(options.method, 'GET')
    assert.equal(options.body, 'caller')
    return [report.report, report.error?.message, report.size]
  } finally {
    process.off('time', timer)
    transport = null
  }
}

const tests = async (compare, protect) => {
  for (let i = 0; i < 64; ++i) {
    for (let kind = 0; kind < 9; ++kind) {
      const { state } = await compare(trial(i, kind))
      assert(!state.error)
    }
  }
  for (const invalid of [1, true, false, [], {}, ['path']]) {
    const { state } = await protect(() => call('arb.reportRequest', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-report-request', 'audit-report', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
