'use strict'

const t = require('tap')
const Yarn = require('../vnpm-adapter/workspaces/arborist/lib/yarn-lock.js')

t.test('overridable splitting, partial rows and foreign values', t => {
  class Custom extends Yarn {
    splitQuoted (text, delimiter) {
      const result = super.splitQuoted(text, delimiter)
      return result.map(part => part.replace('NAME', 'x'))
    }
  }
  const lock = new Custom().parse('NAME@1:\n  version 1\n  resolved https://registry.invalid/NAME#abc\n  dependencies:\n    a NAME')
  const item = lock.entries.get('x@1')
  t.equal(item.resolved, 'https://registry.invalid/x')
  t.same(item.dependencies, { a: 'x' })
  t.throws(() => lock.parse('x:\n  dependencies:\n    malformed extra value'), { line: 3 })
  t.throws(() => lock.parse('    x y'), { position: 0 })
  t.throws(() => lock.parse('  a b'), { line: 1 })
  t.throws(() => lock.parse('  a:'), TypeError)
  const entry = new Yarn.Entry(['x', 'true', 3])
  entry.dependencies = { '1': 2, two: true, three: 'c', four: new String('ok') }
  entry.extra = {}
  entry.integrity = 1
  entry.uid = false
  t.match(entry.toString(), /uid false\n  integrity 1/)
  entry.dependencies.bad = null
  t.throws(() => entry.toString(), TypeError)
  t.end()
})

t.test('deduplication and lookup identity in a cyclic tree', t => {
  const field = (spec, version, options = {}) => ({
    name: 'pkg', package: { dependencies: {}, optionalDependencies: { x: '*' } },
    version, edgesIn: spec.map(spec => ({ spec })), children: new Map(), fsChildren: new Set(),
    root: { path: '/app' }, path: '/app/node_modules/pkg', depth: 1, ...options,
  })
  const base = field([], '')
  const first = field(['b'], '1', { resolved: 'file:../data', isLink: true })
  const second = field(['a', 'b', 'c'], '1')
  const other = field(['d'], '1', { depth: 2, integrity: 'other' })
  base.children.set('a', first).set('b', second).set('c', other)
  first.fsChildren.add(base)
  const lock = Yarn.fromTree(base)
  const chosen = lock.entries.get('pkg@b')
  t.equal(lock.entries.get('pkg@a'), chosen)
  t.equal(lock.entries.has('pkg@c'), false)
  t.match(chosen.toString(), /pkg@c/)
  lock.addEntryFromNode(field(['a', 'd'], '1'))
  t.equal(lock.entries.get('pkg@d'), chosen)
  lock.addEntryFromNode(field(['a'], '1', { integrity: 'other' }))
  lock.addEntryFromNode(field(['a'], '2', { integrity: 'other' }))
  t.equal(chosen.version, '2')
  lock.addEntryFromNode(field(['a'], '3', { integrity: 'no' }))
  t.equal(chosen.version, '2')
  lock.addEntryFromNode(field(['new'], '', { resolved: 'file:../folder' }))
  lock.addEntryFromNode(field(['new'], '4', { resolved: 'file:../folder' }))
  t.equal(lock.entries.get('pkg@new').version, '4')
  lock.addEntryFromNode(field(['e'], ''))
  lock.addEntryFromNode(field(['e'], '5'))
  t.equal(lock.entries.get('pkg@e').version, '5')
  t.end()
})
