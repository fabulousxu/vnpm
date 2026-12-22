'use strict'

const t = require('tap')
const path = '../vnpm-adapter/workspaces/arborist/lib/'
const fromPath = require(path + 'from-path.js')
const consistent = require(path + 'consistent-resolve.js')

t.test('preserve input identity on unparseable sources', async t => {
  const invalid = { raw: 'a@bad tag' }
  t.equal(consistent(invalid, '/a'), invalid)
  t.equal(consistent('file:foo', '/a', {}, true), 'file:foo')
  t.equal(consistent('x@1', '/a', {}, true), '1')
  t.equal(consistent('file:.', '/a', '/a', true), 'file:')
  t.equal(consistent('npm:a@^1', '/a'), 'npm:a@^1')
  const failure = { get name () { throw Object.assign(new Error('broken'), { code: 'EIO' }) } }
  t.throws(() => consistent(failure), { code: 'EIO' })
})

t.test('ignored overrides, absent specs and archive parent', async t => {
  const node = { realpath: '/path', resolved: 'file:/src/a/b.tgz' }
  t.equal(fromPath(node, { name: 'a', overrides: { name: 'b', value: 'file:.' } }), '/src/a')
  t.equal(fromPath(node, { name: 'a', overrides: { name: 'a', value: '' } }), '/src/a')
  t.equal(fromPath(node, {}), '/src/a')
  t.equal(fromPath({ resolved: 'github:user/repo', realpath: '/x' }), '/x')
  t.throws(() => fromPath({ resolved: 'bad value' }), { code: 'EINVALIDTAGNAME' })
})
