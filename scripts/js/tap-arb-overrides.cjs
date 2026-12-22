'use strict'

const t = require('tap')
const OverrideSet = require('../vnpm-adapter/workspaces/arborist/lib/override-set.js')
const inject = require('./fixtures/vnpm-inject.cjs')

t.test('key shadowing, getter order and incomparable roots', t => {
  const input = { x: { '.': '', 'a@1': '2' }, 'a@1': '3', b: '4' }
  const root = new OverrideSet({ overrides: input })
  const x = root.children.get('x')
  const a = x.children.get('a@1')
  t.equal(input.x['.'], '*')
  t.same([...x.ruleset.keys()], ['a@1', 'x', 'b'])
  t.equal(x.getEdgeRule({ name: 'a', rawSpec: '1.0.2',
    get spec () { throw new Error('must use rawSpec') } }), a)
  t.equal(x.getNodeRule({ name: 'a', version: '2.0.1' }), a)
  t.equal(x.getMatchingRule({ name: 'a', version: '3.0.1' }), null)
  t.equal(x.getEdgeRule({ name: 'a', spec: 'xyz' }), a)
  t.equal(x.getEdgeRule({ name: 'a', spec: 'github:o/r' }), x)
  t.equal(OverrideSet.findSpecificOverrideSet(a, root), a)
  t.equal(OverrideSet.findSpecificOverrideSet(root, a), a)
  const other = new OverrideSet({ overrides: { a: '2' } })
  t.equal(OverrideSet.findSpecificOverrideSet(root, other), null)
  t.equal(OverrideSet.doOverrideSetsConflict(root, other), false)
  const lhs = new OverrideSet({ overrides: { a: 'file:../fixture' } })
  t.equal(OverrideSet.haveConflictingRules(lhs, other), false)
  const alias = new OverrideSet({ overrides: { a: 'npm:y@^1' } })
  t.equal(OverrideSet.haveConflictingRules(alias, other), false)
  t.equal(OverrideSet.haveConflictingRules(other, alias), false)
  const invalid = new OverrideSet({ overrides: { a: 'bad tag' } })
  t.equal(OverrideSet.haveConflictingRules(invalid, other), false)
  const indirect = new OverrideSet({ overrides: { a: '$other' } })
  t.equal(OverrideSet.haveConflictingRules(other, indirect), false)
  const right = new OverrideSet({ overrides: { a: '3' } })
  const observe = (level, label) => {
    if (label === 'Found conflicting override rules') {
      throw new Error('refuse this observation')
    }
  }
  process.on('log', observe)
  try {
    t.equal(OverrideSet.haveConflictingRules(other, right), false)
  } finally {
    process.off('log', observe)
  }
  t.equal(OverrideSet.doOverrideSetsConflict(other, right), true)
  t.end()
})

t.test('failure of the comparison service is observable', t => {
  const broken = new Error('reader stopped')
  const { parse } = require('../vnpm-adapter/workspaces/arb-spec.cjs')
  const Service = inject('arborist/lib/override-set.js', {
    'arb-spec.cjs': { parse (key) {
      if (key === 'x@1') {
        throw Object.assign(broken, { code: 'EAPIPROCESS' })
      }
      return parse(key)
    } },
  })
  const a = new Service({ overrides: { x: '1' } })
  const b = new Service({ overrides: { x: '3' } })
  t.throws(() => Service.haveConflictingRules(a, b), broken)
  t.end()
})
