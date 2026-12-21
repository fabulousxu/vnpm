'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const access = require('../../workspaces/libnpmaccess')

const invoke = (name, args, extra) => (lib, opts) => lib[name](...args, { ...opts, ...extra })
const ok = [200, { title: 'registry', read: true }]
const missing = [404, { error: 'missing' }]
const denied = [403, { message: 'denied' }]
const invalid = [200, 'bad']
const failure = [500, 'server']
const actions = {
  getCollaborators: p => [p],
  getVisibility: p => [p],
  setAccess: p => [p, 'public'],
  setMfa: p => [p, 'publish'],
  setPermissions: p => ['@team:group', p, 'read-only'],
  removePermissions: p => ['@team:group', p],
}

async function check (compare, protect, origin, contrast) {
  const scoped = { '@scope:registry': origin + '/scoped/', '@team:registry': origin + '/teams/' }
  for (const [name, args] of Object.entries(actions)) {
    const writes = name.startsWith('set') || name.startsWith('remove')
    const packages = ['p', 'p@^1', 'x@y', '@scope/project', '@scope/project@1.0.0', 'alias@npm:p',
      'p@npm:@scope/project@1', '@scope/pkg@npm:@test/pkg', '0.2', '*', 'foo.bar',
      { raw: '@scope/project' }, { name: 'foo', rawSpec: 'latest' }, { raw: { raw: 'p' } }]
    for (const pkg of packages) {
      for (const opts of [{}, scoped]) {
        const normal = await compare('access', invoke(name, args(pkg), opts), [ok])
        assert.equal(normal.state.kind, 'promise')
        assert(!normal.state.error)
        if (writes) {
          assert.deepEqual(normal.state.result, ['boolean', true])
        }
      }
      for (const reply of [missing, denied, failure, invalid]) {
        const result = await compare('access', invoke(name, args(pkg), scoped), [reply])
        if (reply[0] >= 400) {
          assert.equal(result.state.error.name, 'HttpErrorGeneral')
        }
      }
    }
    const bad = ['file:./x', 'pkg@file:../a', 'http://fixture.test/abc', 'git+https://git.test/repo',
      'bad name', 'a@@', 'pkg@bad tag', 'a@npm:foo@npm:q', 'a.tgz', 'a/b', 'git://git.test/x', 'git:x',
      false, 42, undefined, null, [], Symbol('x'), {}, { raw: 2 }, { name: 'p', rawSpec: 42 },
      { name: false, rawSpec: 'foo' }, { name: 3, rawSpec: '1' }, { name: true, rawSpec: {} }]
    for (const pkg of bad) {
      const result = await compare('access', invoke(name, args(pkg)))
      assert.equal(result.state.kind, 'promise')
      assert(result.state.error)
    }
    for (const raw of ['', 'npm:p@^1', 'npm:@scope/project']) {
      if (writes) {
        const result = await protect('access', invoke(name, args(raw)))
        assert.equal(result.state.error.message, 'Package permissions require a package name')
        const { original, native } = await contrast('access', invoke(name, args(raw)), [ok])
        assert.deepStrictEqual(native, result)
        assert.deepEqual(original.state.result, ['boolean', true])
        if (name === 'setMfa' || name === 'setAccess') {
          assert.equal(original.requests[0].path, '/mock/-/package/undefined/access')
        } else {
          assert(!Object.hasOwn(JSON.parse(original.requests[0].body), 'package'))
        }
      } else {
        await compare('access', invoke(name, args(raw)), [ok])
      }
    }
    const offline = invoke(name, args('@scope/p'), { offline: true })
    const miss = await protect('access', offline)
    assert.match(miss.state.error.message, /cache/)
    const uncached = await contrast('access', offline, [ok])
    assert.deepStrictEqual(uncached.native, miss)
    assert(!uncached.original.state.error)
    const outside = await protect('access', invoke(name, args('p')), [[307, '', { location: '/elsewhere' }]])
    assert.equal(outside.state.error.message, 'Refusing registry redirect outside its credential scope')
  }

  for (const team of ['a', '@scope', 'x:y', '@scope:y', 'a:b:c', 'a:', ':b', 'x?y', 'abc#123', '@scope/z:g',
    '@s:t/u', '@x y:z %', '组织:名称', '']) {
    const list = invoke('getPackages', [team], scoped)
    for (const recipe of [[ok], [missing, ok], [missing, missing], [missing, denied], [denied], [failure], [invalid]]) {
      const result = await compare('access', list, recipe)
      if (recipe.length === 2) {
        assert.match(result.requests[1].path, /^\/mock\/-\/user\//)
        assert.equal(result.requests[1].method, 'GET')
      }
    }
    for (const name of ['setPermissions', 'removePermissions']) {
      const params = name === 'setPermissions' ? [team, '@scope/p', 'write'] : [team, '@scope/p']
      const valid = team.split(':', 2)
      if (valid.length === 2 && valid.every(Boolean)) {
        await compare('access', invoke(name, params, scoped), [ok])
      } else if (name === 'setPermissions') {
        const result = await compare('access', invoke(name, params, scoped))
        assert.match(result.state.error.message, /team must be/)
      } else {
        const call = invoke(name, params, scoped)
        const result = await protect('access', call)
        assert.match(result.state.error.message, /team must be/)
        const mismatch = await contrast('access', call, [ok])
        assert.deepStrictEqual(mismatch.native, result)
        assert.equal(mismatch.original.requests[0].method, 'DELETE')
        assert.deepEqual(mismatch.original.state.result, ['boolean', true])
      }
    }
  }
  for (const item of [false, null, 3, {}, [], undefined]) {
    for (const name of ['getPackages', 'setPermissions', 'removePermissions']) {
      const args = [item, ...actions[name]?.('p').slice(1) || []]
      const result = await compare('access', invoke(name, args))
      assert.equal(result.state.error.name, 'TypeError')
    }
  }
  for (const item of [':..', '@../a:.', 'a:..', './.:.', '..', '.:x']) {
    for (const name of ['getPackages', 'setPermissions', 'removePermissions']) {
      const args = [item, ...actions[name]?.('p').slice(1) || []]
      const result = await protect('access', invoke(name, args))
      assert.equal(result.state.error.message, 'Invalid registry path component')
    }
  }
  for (const mode of ['none', 'publish', 'automation', 'invalid', '', false, null, undefined, 0, {},
    ['none'], ['publish'], Symbol()]) {
    const allowed = ['none', 'publish', 'automation'].includes(mode)
    const result = await compare('access', invoke('setMfa', ['p', mode]), allowed ? [ok] : [])
    assert.equal(Boolean(result.state.error), !allowed)
  }
  for (const value of [undefined, null, {}, ['mode'], false, 9, 'anything', Symbol('s')]) {
    await compare('access', invoke('setAccess', ['p', value]), [ok])
    await compare('access', invoke('setPermissions', ['one:two', 'p', value]), [ok])
  }
}

runCases('access.jsonl', { access }, check).catch(error => {
  console.error(error)
  process.exitCode = 1
})
