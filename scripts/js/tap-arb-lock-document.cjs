'use strict'

const t = require('tap')
const parse = require('../vnpm-adapter/workspaces/arb-lock-document.cjs')
const merge = (base, ours, theirs) => parse([
  '<<<<<<< main', JSON.stringify(ours), '||||||| base', JSON.stringify(base),
  '=======', JSON.stringify(theirs), '>>>>>>> side',
].join('\r\n'))

t.test('lock layout symbols and syntax error details', t => {
  const doc = parse(Buffer.from('\uFEFF{\r\n\t"x": 1\r\n}'))
  t.equal(doc[Symbol.for('newline')], '\r\n')
  t.equal(doc[Symbol.for('indent')], '\t')
  t.equal(doc.x, 1)
  t.equal(parse('1'), 1)
  t.equal(parse('null'), null)
  try {
    parse('{')
    t.fail('truncated lock accepted')
  } catch (error) {
    error.name = 'changed'
    t.equal(error.name, 'JSONParseError')
    t.equal(error.position, 1)
    t.equal(error.code, 'EJSONPARSE')
    t.type(error.systemError, SyntaxError)
    t.equal(Object.prototype.toString.call(error), '[object JSONParseError]')
  }
  t.end()
})

t.test('edits keep unresolved keys and preserve the side layout', t => {
  const side = { keep: 3, array: [1, 2, 3], fields: { val: 2, extra: 8 } }
  const old = { array: [1, 2, 3], fields: { val: 1, removed: 1 }, remove: 2 }
  const mine = { array: [1], fields: { val: 3, new: 4 }, add: 1 }
  const obj = merge(old, mine, { ...side, remove: 0 })
  t.equal(obj.keep, 3)
  t.strictSame(obj.array, [1])
  t.strictSame(obj.fields, { val: 3, extra: 8, removed: undefined, new: 4 })
  t.equal(obj.add, 1)
  t.notOk(Object.hasOwn(obj, 'remove'))
  t.equal(obj[Symbol.for('indent')], '')
  t.equal(merge({ a: { b: 1 } }, { a: { b: 2 } }, {}).a.b, 2)
  const base = { a: { b: { c: 1 } } }
  const current = { a: { b: { c: 2 } } }
  t.equal(merge(base, current, { a: 0 }).a.b.c, 2)
  t.equal(merge(base, current, { a: { b: 3 } }).a.b.c, 2)
  t.throws(() => merge(42, {}, {}), /both arguments/)
  t.end()
})
