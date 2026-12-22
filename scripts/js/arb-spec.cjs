'use strict'

const assert = require('node:assert/strict')
const { shape } = require('./api-live.cjs')
const { old, run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arb-spec.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const parse = (lib, ...args) => lib === Native ? lib.parse(...args) : lib(...args)
const observe = result => {
  const { hosted, subSpec, ...rest } = result
  return [result.constructor.name, Object.keys(result), rest, result.toString(), result.toJSON(),
    JSON.stringify(result),
    subSpec && observe(subSpec),
    hosted && [hosted.constructor.name, Object.keys(hosted), hosted.type, hosted.user, hosted.project,
      hosted.auth, hosted.default, hosted.committish, hosted.opts, hosted.toString(),
      hosted.https({ noCommittish: false }), hosted.sshurl(), hosted.tarball()]]
}

const inputs = ['', ' ', 'x', '@org/p', 'a@', 'abc@^1', '1.0.0', '^1.0.0', '1 - 2',
  'x@*', '@org/a@v2.3.4', '~1', '*', 'latest', 'foo@next', 'foo@npm:bar@2', 'npm:@org/a@*',
  'npm:bar@1', 'npm:bar@npm:baz@1', 'npm:../file', 'npm:*', 'npm:github:u/r',
  'a.tgz', './b.tar', 'file:./a%20b', 'file:/a/../b.tgz', '/home/a', 'file:../c', './x',
  'file://a/b', 'file:///./b', '../a b', '~/x', 'file:~/b', 'file:foo#x', 'file:./r?name',
  'file:😀/文件.tgz', 'http://example.test/a.tgz', 'https://example.test/x?token=test#tag',
  'git://example.test/p', 'git+https://example.test/p.git#main',
  'git+ssh://git@example.test:org/p.git#main', 'github:me/p', 'org/repo', 'user/repo#main',
  'git@github.com:org/p.git#dev', 'gitlab:group/repo#semver:^1.0.0', 'github:me/p#path:libs/p',
  'github:me/p#semver:%5E1::path:dist', 'git+https://github.com/org/project.git#deadbeef',
  'github:x/y#unknown:arg', 'git+ssh://git@github.com/a/b.git#path:first::path:second',
  'git://example.test/a#main::next', 'git://example.test/a#semver:%GG', 'https://', 'ftp:foo',
  'x y', 'node_modules', '@org@x', '💻', '中文', 'a package@x', false, null, 0, 1, {}, undefined]

const tests = async (compare, protect) => {
  for (const base of [undefined, '/tmp/a', 'sub']) {
    for (const arg of inputs) {
      await compare(lib => observe(parse(lib, arg, base)))
      for (const name of ['x', '@org/q', 'bad name', undefined]) {
        await compare(lib => observe(lib.resolve(name, arg, base)))
      }
    }
  }
  for (const arg of ['x@*', '/x', 'file:a.tgz', 'github:me/p', 'npm:b@*']) {
    for (const name of ['p', '@foo/z', 'bad name', '', undefined, false, null, 1]) {
      await compare((lib, effects) => {
        const spec = parse(lib, arg)
        try {
          const changed = spec.setName(name)
          assert.equal(changed, spec)
        } finally {
          effects.push(shape(observe(spec)))
        }
        return observe(spec)
      })
    }
    for (const where of [undefined, '/', '/a']) {
      await compare(lib => {
        const spec = parse(lib, arg, '/')
        const copy = parse(lib, spec, where)
        return [copy === spec, observe(copy)]
      })
    }
  }
  for (const arg of [{ raw: 'a@2' }, { raw: 'file:a', where: '/tmp' },
    { name: '@s/p', rawSpec: '2' }, { name: 'x', rawSpec: 'file:..', where: '/p' }]) {
    await compare(lib => observe(parse(lib, arg)))
  }
  for (const payload of [false, ['resolve'], ['parse', '', '', ''], ['name'], [], 1, {}, null]) {
    const result = await protect(() => call('arb.spec', payload))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-spec', 'spec', Native, tests, old('npm-package-arg'))
  .catch(error => { console.error(error); process.exitCode = 1 })
