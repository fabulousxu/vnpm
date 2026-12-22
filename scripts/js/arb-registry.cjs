'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/registry-resolved.js')
const { call } = require('../../workspaces/arb-client.cjs')

const registry = 'https://mirror.example/npm/a'
const alias = (name, extra) => ({
  valid: true, name: 'slot', spec: 'npm:' + name + '@^1', ...extra,
})
const node = (resolved, ...edgesIn) => ({ resolved, edgesIn })
const allow = (api, resolved, opts, edges) => api.isRegistryResolvedTarball(node(resolved, ...edges), opts)

const tests = async (compare, protect, contrast) => {
  const rules = ['always', 'never', 'npmjs', 'registry.npmjs.org', 'registry.example',
    'https://registry.example:8443', 'http://registry.example:443', 'https://registry.example/npm/b',
    'https://registry.example/npm/b/', 'https://registry.example/npm/b//', 'http://[::1]:8041/r',
    'https://always/', 'https://example.invalid/', 'registry.example:8443', 'bad rule', null, undefined]
  const registries = [registry, registry + '/', registry + '//', 'http://mirror.example:8080/r',
    'http://[::1]:8080/', 'https://registry.example/', 'https://new.example/?t=1#x', 'bad registry']
  for (const reg of registries) {
    for (const replaceRegistryHost of rules) {
      for (const raw of ['https://registry.example/npm/b/pkg.tgz', 'https://registry.example/npm/b',
        'https://registry.example/npm/bb/pkg.tgz', 'https://registry.example/npm/b/',
        'https://registry.example/npm/b//p', 'https://registry.example/npm/a/pkg.tgz',
        'https://registry.example/NPM/b/p', 'https://registry.example/npm/b/p%20q?x=%2f#y',
        'https://registry.example/npm/b/%2e%2e/p', 'https://registry.example/npm/b%2Fp',
        'https://registry.example:8443/npm/b/pkg.tgz', 'http://registry.example:443/p',
        'https://REGISTRY.EXAMPLE:443/', 'https://registry.npmjs.org/p/-/p.tgz', 'http://[::1]:8041/r/p.tgz',
        'git+https://registry.example/org/repo.git', 'git@github.com:npm/cli', 'a/b', 'file:./a.tgz', '../a/',
        'https://%', 'https://[', 'bad tag', '', undefined, null]) {
        await compare(api => {
          const opts = { registry: reg, replaceRegistryHost }
          return [api.registryResolved(raw, opts), allow(api, raw, opts, [alias('@one/a')])]
        })
      }
    }
  }

  for (const a of [registry, registry + '/', registry + '/sub', 'https://other.example/',
    'http://mirror.example/npm/a', 'https://mirror.example:8081/npm/a/', 'bad registry', null]) {
    for (const b of [registry, registry + '/', registry + '/other', 'https://other.example/', undefined]) {
      for (const scope of [undefined, 'two', '@two', 'missing', 4]) {
        for (const path of ['', '/', '/p', 'a/p', '/sub/p', '/other/p', '/p?x=1#f', '/%2e%2e/p']) {
          await compare(api => {
            const opts = { registry, '@one:registry': a, '@two:registry': b, scope }
            const root = alias('@one/p', { from: { isProjectRoot: true } })
            const second = alias('@two/q', { peer: true })
            const ignored = { valid: true, name: '@other/z', spec: '1' }
            const check = (...edges) => allow(api, registry + path, opts, edges)
            return [check(root), check(second), check(root, second), check(ignored, root),
              check(root, { ...second, valid: false }), check(ignored)]
          })
        }
      }
    }
  }
  for (const value of ['always', 'never', 'https://old.example/a', undefined]) {
    for (const prefix of ['https://old.example/a', 'https://old.example/b', 'file:/src', 'bad tag']) {
      await compare((api, effects) => {
        const options = new Proxy({ registry, scope: '@org', replaceRegistryHost: value }, {
          get (target, key) {
            effects.push(String(key))
            return target[key]
          },
        })
        return allow(api, prefix + '/pkg.tgz', options, [alias('@other/p'), alias('@org/q')])
      })
    }
  }

  const previous = 'https://synthetic@old.example/p.tgz'
  for (const host of [registry, 'http://old.example/', 'https://old.example:9000/']) {
    const options = { registry: host, replaceRegistryHost: 'always' }
    const { js, candidate } = await contrast(api => api.registryResolved(previous, options))
    const next = new URL(js.state.value[1])
    assert.equal(next.username, 'synthetic')
    assert.equal(next.origin, new URL(host).origin)
    assert.deepEqual(candidate.state.value, ['undefined', undefined])
  }
  for (const [base, resolved] of [
    ['file:/local/', 'file:/local/a.tgz'],
    ['https://r.example/', 'https://synthetic@r.example/a.tgz'],
    ['https://synthetic@r.example/', 'https://r.example/a.tgz'],
    [registry, previous],
  ]) {
    const { js, candidate } = await contrast(api => allow(api, resolved,
      { registry: base, replaceRegistryHost: 'always' }, [alias('p')]))
    assert.deepEqual(js.state.value, ['boolean', true])
    assert.deepEqual(candidate.state.value, ['boolean', false])
  }
  for (const bad of [null, ['allowed', [], []], ['key', 1], ['rewrite', [], null, '', null], ['source'],
    ['allowed', ['https', 'r', '/', false], [null]], ['rewrite', null, null, '', {}]]) {
    const { state } = await protect(() => call('arb.registry', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-registry', 'registry-resolved', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
