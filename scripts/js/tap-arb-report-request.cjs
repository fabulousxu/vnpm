'use strict'

const t = require('tap')
const Report = require('../vnpm-adapter/workspaces/arborist/lib/audit-report.js')
const run = require('../vnpm-adapter/workspaces/arb-report-request.cjs')

t.test('offline, disabled, single package and empty inventory do not send', async t => {
  for (const [size, options] of [[2, { offline: true }], [2, { audit: false }], [1, {}], [2, {}]]) {
    const calls = []
    const report = new Report({ inventory: { size, query: () => [] } }, options)
    t.equal(await run(report, () => calls.push('init'), () => calls.push('request')), report)
    t.equal(report.report, null)
    t.same(calls, [])
  }
  const report = new Report({ inventory: { size: 1 } })
  t.equal(await run(report), report)
})

t.test('request options and deferred initialization', async t => {
  for (const auditRegistry of [undefined, 'https://selected.invalid/']) {
    const options = { auditRegistry, registry: 'https://default.invalid/', body: 'old', method: 'DELETE' }
    const report = new Report({ inventory: { size: 2 } }, options)
    const body = { a: ['1'] }
    const reply = {}
    const calls = []
    report.prepareBulkData = () => body
    const send = async (path, opts) => {
      calls.push('request')
      t.equal(path, '/-/npm/v1/security/advisories/bulk')
      t.equal(opts.registry, auditRegistry || options.registry)
      t.equal(opts.body, body)
      t.equal(opts.gzip, true)
      t.equal(opts.method, 'POST')
      return { json: async () => { calls.push('json'); return reply } }
    }
    const result = await run(report, async item => {
      calls.push('prepare')
      t.equal(item, report)
      t.equal(report.report, reply)
    }, send)
    t.same(calls, ['request', 'json', 'prepare'])
    t.equal(options.method, 'DELETE')
    t.equal(options.body, 'old')
    t.equal(result, report)
  }
})

t.test('preserve a read error and propagate an initializer rejection', async t => {
  const report = new Report({ inventory: { size: 2 } })
  const error = new Error('controlled')
  report.prepareBulkData = () => ({ x: ['1'] })
  t.equal(await run(report, null, async () => { throw error }), report)
  t.equal(report.error, error)
  t.equal(report.report, null)
  const fail = new Error('initializer')
  const pending = run(report, async () => { throw fail }, async () => ({ json: async () => ({}) }))
  t.equal(await pending.catch(e => e), fail)
})
