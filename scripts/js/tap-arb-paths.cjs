'use strict'

const t = require('tap')
const common = '../vnpm-adapter/workspaces/arborist/lib/'
const relpath = require(common + 'relpath.js')
const retirePath = require(common + 'retire-path.js')
const version = require(common + 'version-from-tgz.js')

t.test('portable paths and invalid host arguments', async t => {
  t.equal(relpath('/a/b', '/a/b'), '')
  t.equal(relpath('/a/b', '/a/c\\d'), '../c/d')
  t.throws(() => relpath('', 0), { code: 'ERR_INVALID_ARG_TYPE' })
  t.throws(() => relpath(null, '/a'), { code: 'ERR_INVALID_ARG_TYPE' })
  t.throws(() => retirePath(false), { code: 'ERR_INVALID_ARG_TYPE' })
  t.equal(retirePath('/path/to/some/thing'), '/path/to/some/.thing-4GeEMv8c')
  t.not(retirePath('/path/to/some/thing/'), retirePath('/path/to/some/thing'))
})

t.test('registry identity takes precedence only on the recognized pathname', async t => {
  t.equal(version(null, '/file'), null)
  t.throws(() => version(null, 'file.tgz'), TypeError)
  t.throws(() => version(undefined, 'file.tgz'), TypeError)
  t.throws(() => version(42, 'file.tgz'), TypeError)
  t.strictSame(version(null, 'https://x/path/-/@org%2fa/-/a-1.0.0.tgz'), { name: '@org/a', version: '1.0.0' })
  t.equal(version('a', 'https://x/q/-/a-1.0.0.tgz'), null)
  t.equal(version('q', 'https://x/a/-/a-1.0.0.tgz?id=1'), null)
})
