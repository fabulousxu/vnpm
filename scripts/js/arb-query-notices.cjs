'use strict'

// Give the reference selector an in-memory response source. The fixture
// has no registry, package files or external input.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const notices = require('../../workspaces/arb-query-notices.cjs')
const query = require('../../workspaces/arb-query-plan.cjs')
const entry = old.resolve('@npmcli/arborist/lib/query-selector-all.js')
const ref = createRequire(entry)
ref('pacote')
const path = ref.resolve('npm-registry-fetch')
const saved = ref(path)
let reply
const read = (...args) => reply(...args)
const select = query(notices(read))
const original = (() => {
  assert(!require.cache[entry])
  try {
    require.cache[path].exports = read
    return ref(entry)
  } finally {
    require.cache[path].exports = saved
  }
})()

const example = (text, version, records, opts = {}, many = false) => async (q, effects) => {
  effects.push([text, version, records, opts])
  const note = n => {
    const context = { old: true }
    return { name: 'sample', location: String(n),
      get version () { effects.push(['version', n]); return n === 3 ? '2.0.0' : version },
      package: { private: n === 4 }, queryContext: context, initial: context }
  }
  const root = { name: 'demo', location: '', isProjectRoot: true }
  root.root = root
  const nodes = many ? [note(1), note(2), note(3), note(4)] : [note(1)]
  root.inventory = new Set([root, ...nodes])
  reply = async (path, settings) => {
    assert.notEqual(text, ':not(*):vuln')
    effects.push(['request', path, settings, settings === opts])
    if (records === 'fail') {
      throw new Error('simulated failure')
    }
    return {
      async json () {
        effects.push('json')
        if (records === 'invalid') {
          throw new SyntaxError('simulated invalid JSON')
        }
        return records === null ? null : { sample: records }
      },
    }
  }
  try {
    const found = await q(root, text, opts)
    if (text === ':root:not(:root):vuln') {
      assert.deepEqual(found, [])
      assert.deepEqual(effects.filter(r => r[0] === 'request').map(r => r[2].body), [{}])
    }
    return found.map(n => n.location)
  } finally {
    reply = null
    effects.push(nodes.map(n => [n.initial === n.queryContext, n.queryContext,
      n.queryContext.advisories?.map(item => records.indexOf(item))]))
  }
}

const tests = async (compare, protect) => {
  const cases = [':vuln', ':vuln()', ':vuln([severity])', ':vuln([severity=low])', ':vuln([cwe])',
    ':vuln([severity=high][severity=low])', ':vuln([cwe=1][cwe=2])', ':vuln([cwe=2][cwe])',
    ':vuln([severity=low][cwe=1])', ':vuln([severity=moderate],[cwe=1],[severity=low])']
  const row = { id: 'sample-record', severity: 'low', cwe: ['CWE-1', 'CWE-2'], vulnerable_versions: '1' }
  const other = { ...row, severity: 'high', cwe: [], vulnerable_versions: '2' }
  const data = [row, other, row]
  for (const text of cases) {
    for (const version of ['1.0.0', '2.0.0', '2.0.0-rc', '3.1.0', '*', '', 'bad', null, 2, undefined]) {
      for (const range of ['*', '1', '^2', '<2 >1', '1 || 2', '>=1.0.0-0', '3.0.0', 'bad', null,
        undefined, [], 1]) {
        await compare(example(text, version, [{ ...row, vulnerable_versions: range }]))
      }
    }
    for (const severity of ['low', 'high', 'other', null, false, 0, undefined]) {
      for (const cwe of [undefined, null, '', 'CWE-1', [], [null], ['CWE-1'], ['CWE-1', 'CWE-2'], 4]) {
        await compare(example(text, '1.0.0', [{ ...row, severity, cwe }]))
      }
    }
    for (const records of [data, null, [null], [false], [], {}, false, undefined, [row, {}], 'fail', 'invalid']) {
      await compare(example(text, '1.0.0', records, {}, true))
    }
  }
  for (const text of [...cases, ':not(*):vuln', ':root:not(:root):vuln', ':vuln:not(:vuln([severity=low]))',
    ':vuln:is(:vuln([cwe]))', ':vuln, :vuln([cwe=1])', ':not(:vuln):vuln', ':not(:vuln), :vuln',
    ':root:vuln', ':vuln(bad)', ':vuln([a])', ':vuln([cwe^=1])']) {
    for (const opts of [{}, { registry: 'first', method: 'PUT', body: 2, gzip: false },
      { auditRegistry: 'other', registry: 'first' }, { auditRegistry: '', registry: 'first' }]) {
      await compare(example(text, '1.0.0', data, opts, true))
    }
  }
  for (const arg of [false, {}, [], ['compile', [{}]], ['compile', [[[], [1]]]], ['applies', 'x']]) {
    const { state } = await protect(() => call('arb.queryNotices', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-query-notices', 'query-selector-all', select, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
