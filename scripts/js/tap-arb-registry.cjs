'use strict'

const t = require('tap')
const lib = '../vnpm-adapter/workspaces/arborist/lib/'
const { registryResolved: rewrite, isRegistryResolvedTarball: allowed } = require(lib + 'registry-resolved.js')

t.test('registry addresses and default selection', async t => {
  const opts = { registry: 'https://r.example/repo' }
  const raw = 'https://r.example/repo/p.tgz'
  const node = { resolved: raw, edgesIn: [{ name: 'p', spec: '1', valid: true }] }
  t.equal(rewrite(raw, opts), raw)
  t.equal(allowed({}, opts), false)
  t.equal(allowed(node, opts), true)
  t.equal(allowed(node, { ...opts, scope: 42 }), false)
  t.equal(allowed(node, { ...opts, scope: 's', '@s:registry': 'https://q.example/' }), false)
  t.equal(allowed(node, { ...opts, scope: '@s', '@s:registry': opts.registry }), true)
  t.equal(allowed({ ...node, resolved: 'https://registry.npmjs.org/x' },
    { get registry () { return this.count++ === 0 ? opts.registry : undefined }, count: 0 }), true)
  t.equal(allowed(node, { registry: 'bad url' }), false)
})

t.test('no cross-site credential transfer or non-web origin exemption', async t => {
  const opts = { registry: 'https://r.example', replaceRegistryHost: 'always' }
  const raw = 'https://synthetic@old.example/x'
  t.equal(rewrite(raw, opts), undefined)
  t.equal(rewrite('https://old.example/x', opts), 'https://r.example/x')
  t.equal(rewrite('https://[', opts), undefined)
  const node = { resolved: 'file:/local/p.tgz', edgesIn: [{ name: 'p', spec: '*', valid: true }] }
  t.equal(allowed(node, { registry: 'file:/local' }), false)
  t.equal(allowed({ ...node, resolved: raw }, opts), false)
})
