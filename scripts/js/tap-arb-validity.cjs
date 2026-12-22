'use strict'

const t = require('tap')
const valid = require('../vnpm-adapter/workspaces/arborist/lib/dep-valid.js')

const parent = () => ({ errors: [], edgesOut: new Map(), realpath: '/project' })

t.test('path validation and foreign JS arguments', async t => {
  const dir = { type: 'directory', fetchSpec: '/project/x' }
  const node = { isLink: true }
  t.throws(() => valid(node, dir, null, parent()), { code: 'ERR_INVALID_ARG_TYPE' })
  t.ok(valid({ ...node, realpath: '/project/y/../x' }, dir, null, parent()))
  t.notOk(valid({}, { type: 'version' }, null, parent()))
  t.notOk(valid({}, { type: 'range', fetchSpec: '1' }, null, parent()))
  t.notOk(valid({}, { type: 'version', fetchSpec: '1' }, null, parent()))
  t.throws(() => valid({ version: 2 }, '1', null, parent()), { name: 'TypeError' })
  t.notOk(valid({ version: 2 }, { type: 'version', fetchSpec: 'bogus' }, null, parent()))
  t.ok(valid({ version: { prerelease: [] } }, { type: 'version', fetchSpec: '*' }, null, parent()))
  t.notOk(valid({ version: '1.0.0' }, { type: 'range', fetchSpec: 3 }, null, parent()))
  t.notOk(valid({}, { type: 42 }, null, parent()))
  const file = { type: 'file', fetchSpec: '/project/q.tgz' }
  t.throws(() => valid({ resolved: 1 }, file, null, parent()), { name: 'TypeError' })
  t.throws(() => valid({ resolved: 'file:a' }, { ...file, fetchSpec: 0 }, null, parent()), { name: 'TypeError' })
  t.ok(valid({ resolved: { replace: () => 'file:/project/q.tgz' } }, file, null, parent()))
  t.notOk(valid({ resolved: { replace: () => null } }, file, null, parent()))
})

t.test('locked unqualified git requests, failed primary request and fallback', async t => {
  const p = parent()
  p.location = ''
  p.root = { meta: { data: { packages: { '': { optionalDependencies: { x: 'a/b' } } } } } }
  const node = { name: 'x', resolved: 'a/b#head' }
  t.ok(valid(node, 'a/b', null, p))
  t.notOk(valid(node, 'a/b#v1', null, p))
  t.ok(valid(node, 'bad name', '*', p))
  t.equal(p.errors.length, 1)
  t.equal(p.errors[0].requested, 'bad name')
  t.equal(p.errors[0].dependency, 'x')
  t.notOk(valid(node, { type: 'alias', subSpec: null }, null, p))
  t.equal(p.errors[1].message, 'Invalid dependency specifier')
})
