'use strict'

const t = require('tap')
const Explain = require('../vnpm-adapter/workspaces/arb-node-explain.cjs')

const node = (fields = {}) => {
  const result = Object.assign(new Explain(), {
    name: 'alias', packageName: 'x', errors: [], package: { name: 'x', version: '1' },
    path: '/p', location: 'package', isTop: true, edgesIn: new Set(), linksIn: new Set(),
  }, fields)
  result.root = result
  return result
}
t.test('root, cycles, delegation, failures, incoming edge selection, shadow links', t => {
  const root = node({ isProjectRoot: true })
  t.strictSame(root.explain(), { location: '/p' })
  const first = node({ isTop: false })
  const second = node()
  const bad = node({ package: {}, packageName: null, errors: [new Error('original')] })
  first.edgesIn.add({ valid: true, explain: path => second.explain(null, path) })
  first.edgesIn.add({ valid: false, from: root, explain: path => root.explain(null, path) })
  first.edgesIn.add({ valid: false, from: first, explain: () => t.fail('ignored') })
  first.linksIn.add(bad)
  second.edgesIn.add({ valid: true, explain: path => first.explain(null, path) })
  const out = first.explain()
  t.equal(first.explain(), out)
  t.equal(out.name, 'alias')
  t.equal(out.dependents.length, 2)
  t.strictSame(out.dependents[0].dependents[0], { name: 'alias', version: '1' })
  t.equal(out.linksIn[0].errors, bad.errors)
  t.not(out.linksIn[0], bad.explain())
  const source = node({ sourceReference: second })
  t.equal(source.explain(), second.explain())
  const invalid = node({ package: {} })
  invalid.root = source
  const other = invalid.explain({ explain: () => 'one' })
  t.equal(other.errors[0].message, 'invalid package: lacks name and/or version')
  t.equal(other.whileInstalling.path, '/p')
  t.strictSame(other.dependents, ['one'])
  t.end()
})
