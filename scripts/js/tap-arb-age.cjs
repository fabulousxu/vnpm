'use strict'

const t = require('tap')
const { isReleaseAgeExcluded: exempt, trustedSpecName: name } =
  require('../vnpm-adapter/workspaces/arborist/lib/release-age-exclude.js')

t.test('stop reading when a valid rule matches the alias target', async t => {
  const target = { registry: true, name: '@org/beta-2' }
  const spec = { type: 'alias', name: 'alias', subSpec: target }
  t.equal(name(spec), '@org/beta-2')
  const rules = ['alias', , '@{org,alt}/{alpha,beta}-{1..3}']
  Object.defineProperty(rules, 3, { get () { throw new Error('too late') } })
  t.equal(exempt(name(spec), rules), true)
  t.equal(exempt(name(spec), ['alias', '@org/**/b', '[!]', '[^]']), false)
  t.equal(name({ ...spec, subSpec: null }), 'alias')
  t.equal(name(undefined), undefined)
  t.equal(exempt(null, ['*']), false)
  t.equal(exempt('p', 'p'), false)
  t.equal(exempt('p', []), false)
})

t.test('identity, invalid pattern, non-string name and UTF-16 length guard', async t => {
  const x = Symbol('id')
  t.equal(exempt(x, [x]), true)
  t.throws(() => exempt('p', [x]), { name: 'TypeError', message: 'invalid pattern' })
  t.throws(() => exempt(x, ['*']), { name: 'TypeError', message: 'p.split is not a function' })
  t.equal(exempt(x, ['']), false)
  t.throws(() => exempt('p', ['😀'.repeat(32769)]), { message: 'pattern is too long' })
  t.equal(exempt('p1', ['p{1..200000}']), false)
  t.equal(exempt('p', ['p/**', '[!]', '[^]']), false)
  t.equal(exempt('p', ['[[:alpha:]]']), true)
})
