'use strict'

const t = require('tap')
const Entry = require('../vnpm-adapter/workspaces/arb-report-range.cjs')
const src = () => ({ id: 31, vulnerable_versions: '<1.1.0', severity: 'moderate' })
const doc = () => ({ name: 'a', versions: { '1.1.0': {}, '1.0.0': {} } })

t.test('loaded and absent versions retain both identity and first answer', t => {
  const seed = src()
  const record = new Entry('a', seed)
  const original = record.versions
  const data = doc()
  t.equal(record.type, 'advisory')
  t.equal(record.load({}, data), record)
  t.equal(record.packument, data)
  t.not(record.versions, original)
  t.strictSame(original, ['1.1.0', '1.0.0'])
  t.strictSame(record.versions, ['1.0.0', '1.1.0'])
  t.ok(record.updated)
  t.ok(record.testVersion('1.0.0'))
  t.notOk(record.testSpec('^1'))
  t.notOk(record.testSpec('^1'))
  t.ok(record.testSpec('1.0.0'))
  const restored = new Entry('a', src()).load(JSON.parse(JSON.stringify(record)), doc())
  t.notOk(restored.updated)
  t.ok(restored.testVersion('1.0.0'))
  t.ok(restored.testVersion('1.0.1'))
  t.notOk(restored.testVersion('1.1.2'))
  t.strictSame(restored.vulnerableVersions, ['1.0.0', '1.0.1'])
  const child = new Entry('b', restored).load({}, { name: 'b' })
  t.equal(child.type, 'metavuln')
  t.equal(child.range, null)
  t.ok(child.testVersion('2.3.4', '1.0.0'))
  t.ok(child.testVersion('2.3.4', '1.1.0'))
  t.notOk(child.testVersion('3.3.4', '1.1.0'))
  t.end()
})

t.test('append into the reused cache array then sort a fresh one', t => {
  const previous = JSON.parse(JSON.stringify(new Entry('a', src()).load({}, doc())))
  const data = { name: 'a', versions: { '1.1.0': {}, '1.0.2': {} } }
  const next = new Entry('a', src()).load(previous, data)
  t.strictSame(previous.versions, ['1.0.0', '1.1.0', '1.0.2'])
  t.strictSame(next.versions, ['1.0.2', '1.1.0'])
  t.strictSame(next.vulnerableVersions, ['1.0.2'])
  t.ok(next.updated)
  t.end()
})

t.test('invalid records, already loaded, sorting errors and encoding failures', t => {
  const fresh = () => new Entry('a', { id: 1 })
  t.throws(() => fresh().load(null, doc()), { name: 'TypeError' })
  t.throws(() => fresh().load({}, 3), { name: 'TypeError' })
  t.throws(() => fresh().load({ id: 'other' }, doc()), { expected: fresh().id, actual: 'other' })
  t.throws(() => fresh().load({}, { name: 'z' }), { expected: 'a', actual: 'z' })
  t.throws(() => fresh().load({}, doc()).load({}, doc()), { message: 'advisory object already loaded' })
  for (const versions of [{ broken: {} }, { '1.0.0': {}, broken: {} }]) {
    const current = fresh()
    t.throws(() => current.load({}, { name: 'a', versions }), { name: 'TypeError' })
    t.equal(current.updated, Object.keys(versions).length === 1)
    t.strictSame(current.versions, Object.keys(versions))
  }
  const cycle = doc()
  cycle.extra = cycle
  t.throws(() => fresh().load({}, cycle), { name: 'TypeError' })
  t.end()
})
