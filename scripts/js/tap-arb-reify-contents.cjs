'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const contents = require('../vnpm-adapter/workspaces/arb-reify-contents.cjs')
const inject = require('./fixtures/vnpm-inject.cjs')
const json = JSON.stringify

t.test('depth one, scope bins, hoisted bundle closure and local shadowing', async t => {
  const dir = t.testdir({ node_modules: {
    '.bin': { tool: 'entry', 'tool.ps1': 'entry' },
    '@s': { root: {
      'package.json': json({ name: '@s/root', bin: { tool: 'x' }, bundledDependencies: ['dep', 'missing'] }),
      x: 'binary', lib: { nested: {} },
      node_modules: {
        dep: {
          'package.json': json({ name: 'dep', dependencies: { own: '*', '@o/shared': '*' } }),
          node_modules: { own: { 'package.json': json({ dependencies: { next: '*' } }) } },
        },
        '@o': { shared: { 'package.json': json({ name: '@o/shared', bin: { run: 'run' },
          dependencies: { dep: '*' } }) } },
        '.bin': { 'run.cmd': 'bin' },
        '@empty': {}, own: {}, next: {}, unrelated: {},
      },
    } },
  } })
  const path = resolve(dir, 'node_modules/@s/root')
  const before = ['../../.bin/tool', '../../.bin/tool.ps1', 'lib', 'package.json', 'x']
  t.same(await contents(path), [...before, 'node_modules/dep', 'node_modules/.bin/run.cmd',
    'node_modules/@o/shared', 'node_modules/next'].map(p => resolve(path, p)))
})

t.test('cache identity, boolean and object declarations, optional deps and missing files', async t => {
  const path = t.testdir({ node_modules: {
    a: { 'package.json': '{' }, b: { 'package.json': 'false' }, c: { 'package.json': '{}' },
  } })
  const supplied = { bundledDependencies: true, dependencies: { a: '*' }, optionalDependencies: { b: '*' } }
  t.same(await contents(path, supplied), ['a', 'b'].map(p => resolve(path, 'node_modules', p)))
  t.same(supplied.bundleDependencies, ['a', 'b'])
  t.notOk('bundledDependencies' in supplied)
  const object = { bundleDependencies: { c: '*' } }
  t.same(await contents(path, object), [resolve(path, 'node_modules/c')])
  t.same(object.bundleDependencies, ['c'])
  t.same(await contents(resolve(path, 'missing')), [])
  t.same(await contents(path, { bundleDependencies: [] }), [])
  t.same(await contents(path), [])
})

t.test('manifest failures are limited to ordinary lookup errors and syntax', async t => {
  const path = t.testdir({ file: 'one' })
  const read = code => inject('arb-reify-contents.cjs', {
    'arb-discovery.cjs': { read: () => { throw Object.assign(new Error('read'), { code }) } },
  })
  t.same(await read('EACCES')(path), [resolve(path, 'file')])
  await t.rejects(read('ESTALE')(path), { code: 'ESTALE' })
  await t.rejects(contents(path, { bin: { '../other': 'x' } }), { code: 'EUNSAFEPATH' })
})
