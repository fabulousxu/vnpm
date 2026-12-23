'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const query = require('../../workspaces/arborist/lib/query-selector-all.js')
const tag = '@npmcli/arborist/lib/query-selector-all.js'
const sample = { versions: { '1.0.0': {}, '1.1.0': {}, '2.0.0': {} },
  time: { '1.1.0': '2020-01-01', '2.0.0': '2022-01-01' } }
const records = [{ id: 'fixture', severity: 'low', cwe: ['CWE-1'], vulnerable_versions: '1' }]
const failed = [404, { error: 'missing example' }]

const invoke = (name, text, opts = {}, repeat = false) => async (select, base, effects) => {
  const root = { location: '', name: 'root', isProjectRoot: true }
  const make = (location, version) => ({ name, location, package: { name }, queryContext: {},
    version, edgesIn: new Set([{ spec: '^1', from: root }]) })
  const first = make('a', '1.0.0')
  const second = make('b', '1.1.0')
  root.root = root
  root.inventory = new Set([root, first, second])
  const options = { registry: base.registry, retry: base.retry, ...opts }
  const cache = new Map()
  if (repeat) {
    options.packumentCache = cache
  }
  const selectIds = async () => {
    try {
      return (await select(root, text, options)).map(n => n.location)
    } finally {
      effects.push([first.queryContext, second.queryContext,
        first.queryContext.versions === second.queryContext.versions, [...cache]])
    }
  }
  const result = await selectIds()
  if (repeat) {
    assert.deepStrictEqual(await selectIds(), result)
  }
  return result
}

const tests = async (compare, protect, origin) => {
  for (const name of ['sample', '@fixture/example']) {
    for (const text of [':outdated', ':outdated(major)', ':outdated(minor)', ':outdated(patch)',
      ':outdated(in-range), :outdated(out-of-range)', ':outdated(unknown)']) {
      for (const opts of [{}, { before: new Date('2020-01-01') },
        { userAgent: 'fixture', headers: { 'x-demo': 'sample' } }, { fullMetadata: true }]) {
        await compare(tag, invoke(name, text, opts), [[200, sample]])
        await compare(tag, invoke(name, text, opts, true), [[200, sample]])
        await compare(tag, invoke(name, text, opts), opts.before ? [failed] : [failed, [200, sample]])
      }
    }
    for (const reply of [[400, { error: 'unavailable' }], [200, '{'], [200, {}],
      [200, { versions: { bad: {} } }], [200, { versions: {} }]]) {
      await compare(tag, invoke(name, ':outdated'), [reply])
    }
    for (const text of [':vuln', ':vuln([severity=low])', ':vuln:not(:vuln([cwe=1]))']) {
      for (const opts of [{}, { auditRegistry: origin + '/audit/' }, { userAgent: 'fixture' }]) {
        await compare(tag, invoke(name, text, opts), [[200, { [name]: records }]])
        await compare(tag, invoke(name, text, opts), [failed])
        await compare(tag, invoke(name, text, opts), [[200, '{']])
      }
    }
    await compare(tag, invoke(name, ':outdated:vuln'), [[200, sample], [200, { [name]: records }]])
    await compare(tag, invoke(name, ':vuln:outdated'), [[200, { [name]: records }], [200, sample]])
    await compare(tag, invoke(name, '#missing:vuln'))
    await compare(tag, invoke(name, '#missing:outdated'))
  }
}
runCases('arb-query.jsonl', { [tag]: query }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
