'use strict'

const t = require('tap')
const Item = require('../vnpm-adapter/workspaces/arborist/lib/vuln.js')
const advisory = (severity, range, versions) => ({
  severity, range, versions, name: 'test', source: 4, testVersion: version => version === '1.0.0',
})

t.test('live version array, range cache and resolving aliases', t => {
  const versions = ['2.0.0', '1.0.0', '1.5.0']
  const a = advisory('low', '>=1.0.0 <2.0.0', versions)
  const item = new Item({ name: 'test', advisory: a })
  t.ok(item.testSpec('npm:target@^1'))
  t.notOk(item.testSpec('*'))
  t.ok(item.testSpec('file:../offline'))
  t.ok(item.testSpec('^3'))
  t.equal(item.simpleRange, '<=1.5.0')
  t.equal(item.range, item.simpleRange)
  t.equal(versions, item.versions)
  t.same(versions, ['1.0.0', '1.5.0', '2.0.0'])
  const b = advisory('high', '>=2.0.0', versions)
  item.addAdvisory(b)
  t.equal(item.simpleRange, '*')
  item.deleteAdvisory(b)
  t.equal(item.severity, 'low')
  t.equal(item.simpleRange, '<=1.5.0')
  t.end()
})

t.test('cycle and multiple dependents, severity changes and release window', t => {
  const pair = name => new Item({ name, advisory: advisory('moderate', '*', ['1.0.0']) })
  const a = pair('a')
  const b = pair('b')
  const c = pair('c')
  a.addVia(b)
  b.addVia(c)
  c.addVia(a)
  c.addVia(b)
  a.fixAvailable = false
  t.equal(c.fixAvailable, false)
  const fix = { isSemVerMajor: true }
  b.fixAvailable = fix
  t.equal(a.fixAvailable, fix)
  a.fixAvailable = { isSemVerMajor: false }
  t.equal(b.fixAvailable, fix)
  a.fixAvailable = true
  t.equal(b.fixAvailable, fix)
  const more = { type: 'metavuln', severity: 'low', versions: a.versions, range: '*', dependency: 'b' }
  a.addAdvisory(more)
  a.deleteAdvisory({})
  t.ok(a.via.has(b))
  a.deleteAdvisory(more)
  t.notOk(b.effects.has(a))
  a.fixBlockedByReleaseAge = { version: '2.0.0' }
  t.equal(a.toJSON().fixBlockedByReleaseAge, a.fixBlockedByReleaseAge)
  t.end()
})
