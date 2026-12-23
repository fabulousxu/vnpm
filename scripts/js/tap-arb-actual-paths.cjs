'use strict'

const t = require('tap')
const { names, parents, installed } = require('../vnpm-adapter/workspaces/arb-actual-paths.cjs')

t.test('scope expansion and parent limits', async t => {
  const dir = t.testdir({ 'a': {}, '@scope': { b: {}, '.retired': {} }, '.gone': {} })
  t.equal(installed, 'node_modules')
  t.strictSame(await names(dir, true), ['@scope/b', 'a'])
  t.strictSame(await names(dir, false), ['.gone', '@scope/.retired', '@scope/b', 'a'])
  await t.rejects(names(dir + '/absent', true), { code: 'ENOENT' })
  t.strictSame(parents('/p/q/r'), ['/p/q', '/p', '/'])
  t.strictSame(parents('/p/q/r', '/p'), ['/p/q', '/p'])
  t.strictSame(parents('/p', '/p'), [])
  t.strictSame(parents('/', '/p'), ['/'])
})
