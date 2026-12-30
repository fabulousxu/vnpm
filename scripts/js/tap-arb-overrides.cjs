'use strict'

const t = require('tap')
const OverrideSet = require('../vnpm-adapter/workspaces/arborist/lib/override-set.js')
const inject = require('./fixtures/vnpm-inject.cjs')

t.test('selector and value are separate observations, aliases use their own target', t => {
  const root = new OverrideSet({ overrides: { 'x@1': '2', 'x@4': '5', x: '6' } })
  const first = root.children.get('x@1')
  const second = root.children.get('x@4')
  const wildcard = root.children.get('x')
  let calls = 0
  const node = {
    name: 'x',
    get version () { return ++calls === 1 ? '4.0.0' : '2.0.0' },
  }
  t.equal(root.getMatchingRule(node), first)
  t.equal(calls, 2)
  t.equal(root.getNodeRule({ name: 'x', version: '4.0.0' }), second)
  t.equal(root.getNodeRule({ name: 'missing' }), root)
  for (const [rawSpec, rule] of [
    ['npm:y@next', first], ['npm:y@1', first], ['npm:y@4.0.0', second],
    ['github:o/r#semver:^4', second], ['github:o/r#semver:', wildcard],
    ['github:o/r', wildcard], ['3.0.0', wildcard],
  ]) {
    t.equal(root.getEdgeRule({ name: 'x', rawSpec }), rule, rawSpec)
  }
  t.equal(root.getEdgeRule({ name: 'x', rawSpec: '', spec: '4.1.0' }), second)
  const broken = new Error('cannot read')
  const bad = { name: 'missing', get rawSpec () { throw broken } }
  t.equal(root.getEdgeRule(bad), root)
  bad.name = 'x'
  t.throws(() => root.getEdgeRule(bad), broken)
  t.end()
})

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

t.test('structural checks read only the selected path and preserve caller errors', t => {
  const make = value => new OverrideSet({ overrides: { x: { '.': value, y: '3' } } })
  const a = make('1')
  const b = make('1')
  const left = a.children.get('x')
  const right = b.children.get('x')
  t.equal(a.isEqual(b), true)
  t.equal(left.isEqual(right), true)
  t.equal(left.isEqual(null), false)
  t.equal(left.isEqual(left), true)
  t.equal(OverrideSet.haveConflictingRules(a, b), false)
  t.equal(OverrideSet.haveConflictingRules(a, a), false)
  t.equal(OverrideSet.haveConflictingRules(a, new OverrideSet({ overrides: {} })), false)
  t.equal(OverrideSet.haveConflictingRules(make('$y'), make('3')), false)
  t.equal(OverrideSet.haveConflictingRules(a, make('not a tag')), false)
  const marker = Object.assign(new Error('name getter'), { code: 'EAPIPROCESS' })
  right.value = '2'
  Object.defineProperty(right, 'name', { get () { throw marker } })
  t.equal(OverrideSet.haveConflictingRules(a, b), false)
  t.equal(OverrideSet.haveConflictingRules(b, a), false)
  Object.defineProperty(left, 'value', { get () { throw marker } })
  t.throws(() => OverrideSet.haveConflictingRules(a, b), marker)
  t.end()
})
