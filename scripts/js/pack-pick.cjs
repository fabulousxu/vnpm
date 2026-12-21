'use strict'

const assert = require('node:assert/strict')
const { appendFileSync } = require('node:fs')
const { join } = require('node:path')
const { inspect } = require('node:util')
const choose = require(join(process.argv[2], 'node_modules/npm-pick-manifest'))
const { pick } = require('../../workspaces/pack-pick.cjs')
const { call } = require('../../workspaces/bridge.cjs')

const sample = name => {
  const pkg = (version, bin, extra) => ({
    name, version, bin, ...extra, dist: { tarball: 'https://example.test/' + version },
  })
  const versions = {
    '1.0.0': pkg('1.0.0', './bin/first'),
    '1.2.0': pkg('1.2.0', ['path/one', 'path/two'], { engines: { node: '>=20' } }),
    '1.3.0': pkg('1.3.0', { 'nested/name': 'bin/../a', missing: '' }, { engines: { npm: '^10' } }),
    '1.4.0': pkg('1.4.0', {}, { deprecated: 'deprecated' }),
    '2.0.0': pkg('2.0.0', true),
    '2.1.0-rc.1': pkg('2.1.0-rc.1', { tool: './tools/main' }),
  }
  const time = Object.fromEntries(Object.keys(versions).map((v, i) => [v, `2025-0${i + 1}-01T01:02:03.004Z`]))
  return { name, versions, time,
    'dist-tags': { latest: '1.2.0', first: '1.0.0', next: '2.1.0-rc.1',
      bad: '9.9.9', canary: '3.0.0', blocked: '4.0.0', old: '1.4.0' },
    stagedVersions: { versions: { '3.0.0': pkg('3.0.0', './stage') } },
    policyRestrictions: { message: 'restricted', versions: { '4.0.0': pkg('4.0.0', './blocked') } } }
}

const observe = async (original, src, wanted, options) => {
  const doc = structuredClone(src)
  const opts = structuredClone(options)
  const tables = [doc.versions, doc.stagedVersions?.versions, doc.policyRestrictions?.versions]
  const rows = tables.flatMap(table => Object.values(table || {}))
  const bins = rows.map(row => row.bin)
  const info = {}
  try {
    const value = await (original ? choose : pick)(doc, wanted, opts)
    info.ok = { value, keys: Object.keys(value), index: rows.indexOf(value),
      dist: rows.findIndex(row => row.dist === value.dist), keysOfBin: Object.keys(value.bin || {}) }
  } catch (e) {
    info.error = {
      type: e.constructor.name, name: e.name, message: e.message, keys: Object.keys(e),
      own: { ...e }, tags: e.distTags === doc['dist-tags'], before: e.before === opts.before,
    }
  }
  const row = { info, bins: rows.map((row, i) => row.bin === bins[i]), doc, opts }
  appendFileSync('pick.jsonl', JSON.stringify({ original, wanted, row }) + '\n')
  return row
}

const main = async () => {
  let direct = 0
  let failed = 0
  let copied = 0
  let protection = 0
  const compare = async (doc, wanted, opts) => {
    const a = await observe(true, doc, wanted, opts)
    const b = await observe(false, doc, wanted, opts)
    assert.deepStrictEqual(b, a, inspect({ direct, wanted, opts, a: a.info, b: b.info }, { depth: 5 }))
    ++direct
    if (a.info.error) {
      ++failed
    } else if (a.info.ok.index < 0) {
      ++copied
    }
  }
  for (const name of ['pkg', '@s/demo']) {
    const doc = sample(name)
    for (const wanted of ['', '*', '1', '^1', '1.2.0', '=1.3.0', 'v1.0.0', '^1.3.0', '>=1',
      '2.x', '2.0.0', '2.1.0-rc.1', '3.0.0', '4.0.0', '5.0.0', '>=3', '^5', '1.x || 2.x',
      ...Object.keys(doc['dist-tags']), 'missing']) {
      for (const opts of [{}, { nodeVersion: 'v16.0.0', npmVersion: '10.0.0' },
        { npmVersion: '12.2.3' }, { includeStaged: true }, { defaultTag: 'old' },
        { defaultTag: 'next' }, { defaultTag: 'missing' }, { defaultTag: 'first' },
        { before: new Date('2025-01-01') }, { before: new Date('2025-02-01T01:02:03.003Z') },
        { before: new Date('2025-02-01T01:02:03.004Z') }, { before: '2025-04-01' },
        { avoid: '1.x' }, { avoid: '1.2.x' }, { avoid: '2.x' }, { avoid: '*' },
        { avoid: '1.0.0', avoidStrict: true }, { avoid: '^1', avoidStrict: true },
        { avoid: '*', avoidStrict: true }, { avoid: '*', avoidStrict: true, includeStaged: true }]) {
        await compare(doc, wanted, opts)
      }
    }
    for (const wanted of ['', '*', '1', '1.0.0', 'latest', 'next', '>=2', 'file:../p', 'foo bar']) {
      for (const data of [{ name }, {}, { versions: {} }, { name, versions: null },
        { name, versions: { '1.0.0': { name, version: '1.0.0' } } },
        { name, versions: { bad: {}, '2.0.0-rc': { name, version: '2.0.0-rc' } } }]) {
        await compare(data, wanted, {})
      }
    }
  }
  for (const arg of [null, [], [null, '*', {}], [{}, 1, {}], [{}, '*', null], [{}, '*', { before: false }],
    [{}, '*', { before: 'NaN' }]]) {
    const code = arg?.[2]?.before === 'NaN' ? 'EINVALIDTIME' : 'EAPIPROTOCOL'
    await assert.rejects(call('pack.pick', arg), { code })
    appendFileSync('pick.jsonl', JSON.stringify({ original: false, arg, code }) + '\n')
    ++protection
  }
  console.log(JSON.stringify({ direct, failed, copied, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
