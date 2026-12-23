'use strict'

// Run every pinned local selector on another graph, then probe typed
// manifest fields, getter order and invalid semver operators directly.
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const matching = require('../../workspaces/arb-query-match.cjs')
const select = require('../../workspaces/arb-query-plan.cjs')(() => matching)
const Node = old('@npmcli/arborist/lib/node.js')
const root = new Node({ path: '/p', pkg: { name: 'p', dependencies: { a: '1', missing: '*' },
  version: '1.0.0', keywords: ['one', 'Two', 'a.b'], size: 23, funding: [{ type: 'GH' }],
  authors: [[{ name: 'abc', meta: { display: 'A' } }]], engines: { node: '>=16' } } })
const a = new Node({ parent: root, name: 'a', pkg: { name: 'a', version: '1.0.0-rc.1',
  engines: { node: '^18.0.0' }, scripts: { test: 'run' }, dependencies: { bar: '^1.0.0' } } })
new Node({ parent: a, name: 'bar', pkg: { name: 'bar', version: '1.2.3', engines: { node: '<20' } } })
new Node({ parent: root, name: '@org/x', pkg: { name: '@org/x', version: '2.2.0', private: true } })
new Node({ parent: root, name: '.hidden', pkg: { name: 'hidden', thing: false } })
const rows = query => async (q, effects) => {
  effects.push(query)
  const result = await q(root, query)
  return result.map(n => n.queryContext?.missing ? n.pkgid : n.location)
}
const scalar = (query, value) => async (q, effects) => {
  const m = new Proxy({ value, nested: { value }, engines: { node: value } }, {
    get (obj, key) { effects.push(String(key)); return obj[key] },
  })
  const n = { location: '', get package () { effects.push('package'); return m } }
  n.root = n
  n.inventory = new Set([n])
  const result = await q(n, query)
  return [result.length, result[0] === n]
}
const tests = async (compare, protect) => {
  const src = readFileSync(resolve(process.argv[2], 'workspaces/arborist/test/query-selector-all.js'), 'utf8')
  const upstream = Array.from(src.matchAll(/^    \['([^']*)',/gm), m => m[1])
  const local = upstream.filter(s => !s.includes(':outdated') && !s.includes(':vuln'))
  assert.equal(upstream.length, 181)
  assert.equal(local.length, 158)
  for (const text of local) {
    await compare(rows(text))
  }
  for (const pattern of ['', '*', '.*', '**/bar', 'node_modules/*', 'node_modules/@org/*',
    'node_modules/{a,b}', '**/[ab]*', 'node_modules/?', 'node_modules/@(a|b)', './node_modules/a',
    '../p/node_modules/a', '/p/node_modules/a', '**/.hidden', 'node_modules/**/bar']) {
    await compare(rows(`:path(${pattern})`))
  }
  const values = [undefined, null, '', 0, 1, 10, -1.5, false, true, {}, [], [null, false, 1, ''],
    ['a', 'B'], 'abc', 'A', 'a-b', 'abc Apple', 'déjà', 'É', 'a0', '1.2.3', ['one', 'a b'], [true, 3]]
  for (const op of ['', '=', '~=', '*=', '|=', '^=', '$=']) {
    for (const token of ['', 'a', 'B', 'é', '1', 'apple', 'abc']) {
      for (const flag of ['', ' i']) {
        const matcher = op ? `[value${op}"${token}"${flag}]` : '[value]'
        for (const v of values) {
          await compare(scalar(matcher, v))
          await compare(scalar(`:attr(nested,${matcher})`, v))
        }
      }
    }
  }
  for (const op of ['infer', 'eq', 'neq', 'gt', 'gte', 'lt', 'lte', 'satisfies', 'subset', 'intersects',
    'ltr', 'gtr', 'unknown']) {
    for (const expr of ['1.2.3', 'v1.2.3+1', '1.2.3-rc.1', '1', '^1.2.0', '>=2.0.0', '<1 || >=3', 'bad']) {
      for (const actual of ['1.2.3', '1.2.4', '1.2.3-beta.2', '2.0.0', '0.8.0', '^1', '>=1.0.0', '*',
        undefined, 12, null, 'invalid']) {
        await compare(scalar(`:semver(${expr}, [value], ${op})`, actual))
        await compare(scalar(`:semver(:attr(engines,[node]), ${expr}, ${op})`, actual))
      }
    }
  }
  for (const expr of [':semver()', ':semver', ':semver(1.0.0,[version],unknown)', ':semver(1, 2)',
    ':semver(bad)', ':attr(foo)', ':attr()', ':semver([a],[b])', ':semver(1,[version],[bad])']) {
    await compare(rows(expr))
  }
  for (const data of [null, {}, [], ['attribute', '!=', '1', '2'], ['path', 0, 'a'],
    ['validate', true], ['version', '1', 'gt', 1]]) {
    const { state } = await protect(() => call('arb.queryMatch', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-query-match', 'query-selector-all', select, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
