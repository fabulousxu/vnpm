'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const updates = require('../../workspaces/arb-query-updates.cjs')
const query = require('../../workspaces/arb-query-plan.cjs')
const ref = createRequire(old.resolve('@npmcli/arborist/lib/query-selector-all.js'))
const pacote = ref('pacote')
const select = (...args) => query(updates(pacote.packument))(...args)
const matrix = (versions, time) => ({ versions: Object.fromEntries(versions.map(v => [v, {}])), time })
const common = matrix(['2.0.0', '1.1.0+build', '1.0.0', '1.1.0', '1.0.1', '1.2.0-0', '0.2.3'],
  { '2.0.0': '2026-01-01', '1.0.0': 'bad', '1.0.1': '2025-01-01', '0.2.3': 0, '1.1.0': '2024-06-01' })

const examine = (text, current, spec, doc, options, twin = false) => async (q, effects) => {
  effects.push([text, current, spec, doc, options])
  const original = pacote.packument
  const make = (name, location, version, range) => {
    const edge = {
      get spec () { effects.push(['range', location]); return range },
      get from () { effects.push(['from', location]); return { location: 'user' } },
    }
    return { name, location, package: {}, edgesIn: new Set([edge, { spec: '^2', from: { location: '' } }]),
      get version () { effects.push(['version', location]); return version },
      queryContext: { outdated: { earlier: 1 }, key: 77 } }
  }
  const a = make('a', 'A', current, spec)
  const b = make('a', 'B', '1.1.0', spec)
  const p = make('unused', 'p', '1.0.0', '')
  p.package.private = true
  const root = { location: '', isProjectRoot: true }
  root.root = root
  root.inventory = new Set([root, p, a])
  if (twin) {
    root.inventory.add(b)
  }
  const opts = { ...options, fullMetadata: true }
  pacote.packument = async (key, settings) => {
    effects.push(['read', key, settings === opts, settings])
    if (doc === 'reject') {
      throw new Error('synthetic document failure')
    }
    return doc
  }
  try {
    const items = await q(root, text, opts)
    return items.map(n => n === a ? 'first' : n === b ? 'second' : n.location)
  } finally {
    pacote.packument = original
    effects.push([opts.fullMetadata, a.queryContext, b.queryContext, p.queryContext,
      a.queryContext.versions === b.queryContext.versions])
  }
}

const tests = async (compare, protect) => {
  const kinds = [':outdated', ...['any', 'major', 'minor', 'patch', 'in-range', 'out-of-range',
    'unknown', ''].map(k => `:outdated(${k})`)]
  for (const text of kinds) {
    for (const current of ['0.0.1', '1.0.0', '1.0.1', '1.1.0-alpha', '1.0.0-pre', '1.2.0', '2.0.0',
      '3.4.5', 'invalid', undefined, null, 23]) {
      for (const spec of ['^1', '1.x', 'latest', '*', '>=1.2.0-0 <2', undefined, null]) {
        await compare(examine(text, current, spec, common))
      }
    }
    for (const doc of [matrix([]), matrix(['1.0.0']), matrix(['1.1.0-beta.4']), matrix(['bad']),
      matrix(['v1.2.3', '1.2.3', '1.2.3+linux']), matrix(['1.0.0', 'bad']), matrix(['bad', 'other']),
      matrix(['0.1.0', '0.0.1', 'zzz']), matrix(['2.0.0-rc', '2.0.0']), matrix(['0.0.5']),
      { versions: null }, {}, null, 'reject']) {
      for (const current of ['0.0.4', '1.0.0-alpha', '1.1.0-alpha', '1.1.1-a', '1.9.0', true]) {
        await compare(examine(text, current, '*', doc))
      }
    }
  }
  for (const text of [...kinds, ':outdated, :outdated(major)', ':outdated:outdated',
    ':outdated(in-range), :outdated(out-of-range)', ':is(:outdated)', ':not(:outdated(major))']) {
    for (const before of [undefined, 0, 1, new Date('2025-01-01'), new Date('2030-01-01'), 'x']) {
      for (const excludes of [[], ['a'], ['*'], ['x', 'other']]) {
        const opts = { before, minReleaseAgeExclude: excludes }
        for (const doc of [common, matrix(['1.0.0', '1.2.0']), 'reject']) {
          await compare(examine(text, '1.0.0', '^1', doc, opts, true))
        }
      }
    }
  }
  for (const data of [{}, [], ['mode', 2], ['versions', [1]], ['change', '1'], ['edge', '1', {}, true]]) {
    const { state } = await protect(() => call('arb.queryUpdates', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-query-updates', 'query-selector-all', select, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
