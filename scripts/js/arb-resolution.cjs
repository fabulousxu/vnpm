'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/from-path.js')
const consistent = require('../../workspaces/arborist/lib/consistent-resolve.js')
const { call } = require('../../workspaces/arb-client.cjs')

const tests = async (compare, protect, contrast) => {
  const reference = old('@npmcli/arborist/lib/consistent-resolve.js')
  const sources = [false, '', undefined, null, 0, 1, {}, [], 'test', 'testing@next', 'npm:thing@1',
    'git+https://example.test/project', 'git+ssh://git@example.test:user/test.git',
    'git+https://me:test@github.com/a/b.git#HEAD', 'a/b#v1', 'github:user/project', 'gitlab:me/r',
    'git://github.com/a/b.git', 'git@github.com:a/b.git', 'github:user/p#unknown:main',
    'p@github:user/p#semver:^1', 'git://example.test/a#main', 'https://example.test/p',
    'foo@http://example.test/q', 'foo@*', 'ftp://test/q', 'bad tag', '@foo/bar@2', 'file:.',
    'file:foo.tgz', '../a.tgz', './foo.tar', 'file:/x/y/z.tar.gz', './directory', 'b@file:../x',
    'file:~/q', 'file:./a b', 'file:../😀', 'file:/other/file%20test.tgz',
    { name: 'x', rawSpec: 'file:a', where: '/s' }, { raw: 'file:./p.tgz' }, { raw: 'bad tag' }]
  for (const raw of sources) {
    for (const base of [undefined, '/src/a', 'relative']) {
      for (const target of [null, '/src/b', '.', '/src/a', 1]) {
        for (const relative of [false, true]) {
          await compare(impl => {
            const result = (impl === Native ? consistent : reference)(raw, base, target, relative)
            return [result, result === raw]
          })
        }
      }
    }
    for (const kind of ['none', 'empty', 'match', 'other', 'missing', 'false']) {
      for (const virtual of [false, true]) {
        await compare((from, effects) => {
          const wrap = (label, obj) => new Proxy(obj, {
            get (o, key) { effects.push([label, key]); return o[key] },
          })
          const sourceReference = virtual && wrap('source', { root: { realpath: '/virtual' } })
          const node = wrap('node', { resolved: raw, realpath: '/node', root: { realpath: '/root' },
            sourceReference })
          const overrides = kind !== 'empty' && wrap('overrides', {
            name: kind === 'other' ? 'b' : 'a',
            value: kind === 'missing' ? undefined : kind === 'false' ? false : 'file:./src',
          })
          const edge = kind === 'none' ? undefined : wrap('edge', { name: 'a', overrides })
          return from(node, edge)
        })
      }
    }
  }
  for (const node of [null, undefined, {}, { sourceReference: {} }, { resolved: 'https://' }]) {
    for (const edge of [undefined, { name: 'x', overrides: { value: '1', name: 'x' } }]) {
      await compare(from => from(node, edge))
    }
  }
  for (const code of ['EIO', 'EACCES', 'EAPIPROCESS']) {
    const { js, candidate } = await contrast(impl => {
      const value = { get name () { throw Object.assign(new Error('getter'), { code }) } }
      return (impl === Native ? consistent : reference)(value) === value
    })
    assert.equal(js.state.value[1], true)
    assert.equal(candidate.state.error.properties[1][0][3][1], code)
  }
  for (const invalid of [null, ['base'], ['format'], ['base', 1, 2, 'file', ''], true]) {
    const { state } = await protect(() => call('arb.resolution', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-resolution', 'from-path', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
