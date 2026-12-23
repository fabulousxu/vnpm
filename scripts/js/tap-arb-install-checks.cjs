'use strict'

const t = require('tap')
const client = require('../vnpm-adapter/workspaces/arb-client.cjs')
const { checkEngine, checkPlatform } = require('../vnpm-adapter/workspaces/arb-install-checks.cjs')

t.test('node, npm and force have independent effects', t => {
  const pkg = { _id: 'x@2', engines: { node: '>=3', npm: '~2.0.0' } }
  t.equal(checkEngine({}, null, null), undefined)
  t.equal(checkEngine(pkg, '', 'v3.0.0'), undefined)
  t.equal(checkEngine(pkg, '2.0.1', '1.0.0', true), undefined)
  t.throws(() => checkEngine(pkg, '1.0.0', '1.0.0', true), {
    message: 'Unsupported engine', pkgid: 'x@2', code: 'EBADENGINE', required: pkg.engines,
    current: { node: '1.0.0', npm: '1.0.0' },
  })
  t.throws(() => checkEngine({ engines: { npm: true } }, '1.0.0'), { code: 'EBADENGINE' })
  t.throws(() => checkEngine(pkg, null, 'bad'), { code: 'EBADENGINE' })
  t.throws(() => checkEngine(pkg, null, 1), TypeError)
  t.throws(() => checkEngine({ engines: { node: 'bad' } }, null, 1), { code: 'EBADENGINE' })
  t.throws(() => checkEngine({ engines: { node: '*' } }, null, 1), TypeError)
  t.equal(checkEngine({ engines: { node: '*' } }, null, { prerelease: [] }), undefined)
  t.end()
})

t.test('positive and negative requirements including malformed entries', t => {
  const env = { os: 'linux', cpu: 'x64', libc: 'glibc' }
  t.equal(checkPlatform({ os: 'linux', cpu: ['x64'], libc: 'glibc' }, false, env), undefined)
  t.equal(checkPlatform({ os: 'unknown' }, true), undefined)
  t.equal(checkPlatform({}), undefined)
  t.throws(() => checkPlatform({ os: ['!linux', null] }, false, env), { code: 'EBADPLATFORM' })
  t.throws(() => checkPlatform({ os: [null] }), TypeError)
  t.throws(() => checkPlatform({ os: ['!linux', 'other'] }, false, { os: '!linux' }), {
    code: 'EBADPLATFORM', current: { os: '!linux' },
  })
  t.throws(() => checkPlatform({ cpu: 'other' }, false, env), { code: 'EBADPLATFORM' })
  t.throws(() => checkPlatform({ libc: 'musl' }, false, env), { code: 'EBADPLATFORM' })
  t.throws(() => checkPlatform({ libc: 'any' }, false, { os: 'other' }), { code: 'EBADPLATFORM' })
  t.end()
})

t.test('libc family is cached and process flags survive a failed report', t => {
  for (const [source, header, sharedObjects, expected] of [
    ['GNU C Library', {}, [], 'glibc'], ['musl', {}, [], 'musl'], ['other', {}, [], null],
    [null, { glibcVersionRuntime: '2' }, undefined, 'glibc'],
    [null, undefined, ['path/ld-musl-x.so'], 'musl'], [null, {}, [], null], [null, {}, [], 'error'],
  ]) {
    let reads = 0
    const report = { excludeNetwork: false, getReport () {
      t.equal(report.excludeNetwork, true)
      if (expected === 'error') {
        throw new Error('report unavailable')
      }
      return { header, sharedObjects }
    } }
    const api = t.mock('../vnpm-adapter/workspaces/arb-install-checks.cjs', {
      '../vnpm-adapter/workspaces/arb-client.cjs': client,
      'node:process': { report, platform: 'linux', arch: 'x64' },
      'node:fs': { readFileSync (path) {
        reads++
        t.equal(path, '/usr/bin/ldd')
        if (source === null) {
          throw new Error('absent')
        }
        return source
      } },
    })
    if (expected === 'error') {
      t.throws(() => api.checkPlatform({}), { message: 'report unavailable' })
    } else {
      for (let i = 0; i < 2; i++) {
        t.throws(() => api.checkPlatform({ cpu: 'arm' }), {
          code: 'EBADPLATFORM', current: { os: 'linux', cpu: 'x64', libc: expected },
        })
      }
    }
    t.equal(report.excludeNetwork, false)
    t.equal(reads, 1)
  }
  t.end()
})
