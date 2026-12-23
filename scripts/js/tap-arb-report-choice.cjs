'use strict'

const t = require('tap')
const choice = require('../vnpm-adapter/workspaces/arb-report-choice.cjs')
const Item = require('../vnpm-adapter/workspaces/arborist/lib/vuln.js')
const list = ['1.0.0', '1.1.0', '2.0.0']
const make = range => new Item({ name: 'demo', advisory: {
  severity: 'low', range, versions: list.slice(), packument: {
    name: 'demo', 'dist-tags': { latest: '2.0.0' },
    versions: Object.fromEntries(list.map(version => [version, { name: 'demo', version }])),
    time: { '1.0.0': '2018-01-01', '1.1.0': '2019-01-01', '2.0.0': '2020-01-01' },
  },
} })

t.test('force and normal recommendations keep distinct return shapes', t => {
  const item = make('1.0.0')
  t.equal(choice.fix(item, '^1', {}), true)
  t.equal(choice.fix(item, 'file:../demo', {}), false)
  t.strictSame(choice.fix(make('^1'), 'npm:demo@^1', {}),
    { name: 'demo', version: '2.0.0', isSemVerMajor: true })
  t.equal(choice.fix(make('*'), '*', {}), false)
  t.end()
})

t.test('lift cutoff, compare with limited selection, preserve Date identity', t => {
  const item = make('1.0.0')
  t.equal(choice.window(item, '^1', {}), false)
  t.throws(() => choice.window(item, 'file:../demo', { before: new Date('2020-01-01') }),
    { message: 'Only tag, version, and range are supported' })
  for (const year of [2017, 2018, 2019, 2021]) {
    const before = new Date(Date.UTC(year, 6, 1))
    const settings = { before }
    const result = choice.window(item, 'npm:demo@^1', settings)
    if (year < 2019) {
      t.strictSame(result, { version: '1.1.0', before })
      t.equal(result.before, before)
    } else {
      t.equal(result, false)
    }
    t.equal(choice.window(item, '^1', { before, minReleaseAgeExclude: ['demo'] }), false)
  }
  t.end()
})
