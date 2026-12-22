'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/dep-valid.js')
const { call } = require('../../workspaces/arb-client.cjs')

const parent = (options = {}) => ({
  errors: [], edgesOut: new Map(), location: 'a', realpath: '/app/a', ...options,
})
const locked = pkg => ({ root: { meta: { data: { packages: { a: pkg } } } } })
const test = (child, requested, accept, options) => valid => {
  const p = parent(options)
  const result = valid(child, requested, accept, p)
  return {
    result,
    errors: p.errors.map(e => [e.name, e.message, e, e.requested === requested]),
  }
}

const tests = async (compare, protect, contrast) => {
  for (const version of [undefined, null, '', 3, '1', '1.2.3', 'v1.2.3', '01.02.03', '1.2.3-pre.1',
    '1.2.3+ok', '1.0.1-rc', '1.9.0', '2.0.0', '99999999999999999999.0.0', 'bogus']) {
    for (const requested of ['', '*', '^1.0.0', '=1.2.3', '>=1.2.0 <2', '1 || 2', '1.2.3',
      '1.2.3-beta', '~01.2', 'v1.2.3', '1.2.3 - 1.5', '1.x', '>=1.2.3-pre', 'npm:real@1',
      'npm:@s/p@^1.2.0', 'npm:real@bad tag', 'bad tag', 'workspace:p', 'latest', false, null,
      1, {}, { type: 'range', fetchSpec: '*' }, { type: 'version', fetchSpec: '*' },
      { type: 'range', fetchSpec: 3 }, { type: 'alias' }, { type: 'alias', subSpec: '1.2.3' }]) {
      for (const accept of [undefined, '*', '2', 'another bad tag']) {
        await compare(test({ name: 'x', version }, requested, accept))
      }
    }
  }

  const archive = '/app/q-1.tgz'
  for (const realpath of ['/app/a', '/app/b', '/app/a/../b', '/app/path/b', undefined]) {
    for (const installLinks of [false, true]) {
      for (const isLink of [false, true]) {
        for (const isWorkspace of [false, true]) {
          for (const value of ['./', '../b', 'file:/app/b', 'file:b', 'file:../q-1.tgz']) {
            for (const resolved of [undefined, 'file:/app/path/x.tgz', 'file:/app/path/b']) {
              await compare(test({ name: 'x', realpath, isWorkspace, isLink, package: {} }, value, null,
                { installLinks, resolved }))
            }
          }
        }
      }
    }
  }

  for (const resolved of [undefined, null, '', 'file:' + archive, 'file:\\app\\q-1.tgz',
    'file:../q-1.tgz', 'https://host/q.tgz', 'git://h/p.git', 'a/b', 2, {}]) {
    for (const _requested of [null, {}, { saveSpec: 'file:../q-1.tgz' }]) {
      for (const isLink of [true, false]) {
        for (const value of ['file:../q-1.tgz', 'https://host/q.tgz', 'latest',
          'npm:foo@latest', { type: 'file', fetchSpec: 1 }]) {
          await compare(test({ name: 'q', resolved, isLink, package: { _requested } }, value, null))
        }
      }
    }
  }

  const pin = 'a'.repeat(40)
  const req = ['a/b', 'a/b#main', 'a/b#next', 'a/b#semver:^1', 'a/b#semver:2', 'c/d#main',
    'git+https://host/org/p.git#main', 'git+https://host/org/p.git#' + pin,
    ...[7, 39, 40, 41, 63, 64, 65].map(n => 'a/b#' + 'a'.repeat(n)), 'github:a/b#' + 'z'.repeat(40)]
  for (const resolved of ['', 'a/b', 'a/b#main', 'a/b#' + pin, 'a/b#' + 'a'.repeat(64),
    'git+ssh://git@github.com/a/b.git#' + pin, 'git+https://host/org/p.git#main', 'https://host/a.tgz']) {
    for (const value of req) {
      for (const record of [{}, { dependencies: { x: 'a/b#main' } }, { peerDependencies: { x: 'a/b#next' } },
        { devDependencies: { x: 'a/b' } }, { optionalDependencies: { x: '1' } },
        { dependencies: { x: 'wrong input' } }, { dependencies: { x: '' }, devDependencies: { x: 'a/b#main' } },
        { dependencies: { x: 'a/b#next' }, optionalDependencies: { x: 'a/b#main' } }]) {
        await compare(test({ name: 'x', resolved, version: '2.0.1', package: { version: '1.2.3' } },
          value, null, locked(record)))
      }
    }
  }

  for (const raw of ['*', '1', '1.2.3', 'file:../x', 'file:../x.tgz', 'latest', 'npm:x@1', 'a/b',
    'a/b#main', 'a/b#' + pin, 'a/b#semver:^1', null, { type: 'bad' }, 'bad tag']) {
    for (const stop of ['', 'child.name', 'child.resolved', 'child.version', 'parent.root', 'parent.edgesOut']) {
      await compare((valid, effects) => {
        const watch = (label, obj) => new Proxy(obj, {
          get (target, name) {
            const key = label + '.' + String(name)
            effects.push(key)
            if (key === stop) {
              throw new Error(key)
            }
            return target[name]
          },
        })
        const child = watch('child', {
          name: 'x', isLink: false, version: '1.2.3', resolved: 'a/b#main', package: { version: '1.2.3' },
        })
        const p = watch('parent', parent(locked({ dependencies: { x: 'a/b' } })))
        return [valid(child, raw, null, p), p.errors.map(e => [e.name, e.message, e])]
      })
    }
  }
  for (const code of ['EAPIPROCESS', 'EIO']) {
    const { js, candidate } = await contrast(valid => {
      const owner = parent()
      Object.defineProperty(owner, 'edgesOut', {
        get () { throw Object.assign(new Error('transport'), { code }) },
      })
      return valid({ name: 'x' }, '^1', '*', owner)
    })
    assert.equal(js.state.value[1], false)
    assert.equal(candidate.state.error.properties[1][0][3][1], code)
  }
  for (const bad of [false, {}, ['repo', 1, 1], ['request'], ['pin', null], ['version', '', null], null]) {
    const { state } = await protect(() => call('arb.validity', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-validity', 'dep-valid', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
