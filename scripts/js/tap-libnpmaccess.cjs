'use strict'

const t = require('tap')
const nock = require('nock')
const access = require('../vnpm-adapter/workspaces/libnpmaccess')

nock.disableNetConnect()
const options = { registry: 'http://fixture.test' }

t.test('parsed name and nested raw request handling', async t => {
  const circular = {}
  circular.raw = circular
  await t.rejects(access.getVisibility(circular, options), RangeError)
  await t.rejects(access.getVisibility({ raw: {} }, options), TypeError)
  await t.rejects(access.getVisibility({ name: 7, rawSpec: '1' }, options), { code: 'EINVALIDPACKAGENAME' })
  await t.rejects(access.getVisibility({ name: 'ok', rawSpec: 7 }, options), TypeError)
  await t.rejects(access.getPackages(null), TypeError)
  await t.rejects(access.getPackages(false), TypeError)
  await t.rejects(access.setMfa('p', Symbol('none')), TypeError)
  await t.rejects(access.setMfa('p', ['none']), /Invalid mfa setting/)
  const endpoint = nock(options.registry)
  endpoint.get('/-/package/@org%2fp/visibility').twice().reply(200, { level: 'restricted' })
  for (const pkg of [{ raw: { raw: '@org/p' } }, { name: '@org/p', rawSpec: '1' }]) {
    t.same(await access.getVisibility(pkg, options), { level: 'restricted' })
  }
  endpoint.done()
})

t.test('package fallback may run only on missing org or team', async t => {
  const endpoint = nock(options.registry)
  endpoint.get('/-/org/org/package').reply(403, 'denied')
  endpoint.get('/-/team/org/abc/package').reply(404, 'missing')
  endpoint.get('/-/user/org/package').reply(200, { p: 'read' })
  endpoint.post('/-/package/pkg/access').reply(404, 'absent')
  await t.rejects(access.getPackages('org', options), { code: 'E403' })
  t.same(await access.getPackages('org:abc', options), { p: 'read' })
  await t.rejects(access.setAccess('pkg', 'public', options), { code: 'E404', pkgid: 'pkg@*' })
  endpoint.done()
})
