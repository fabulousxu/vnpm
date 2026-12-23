'use strict'

const t = require('tap')
const api = require('../vnpm-adapter/workspaces/arb-script-identity.cjs')
const trusted = api.getTrustedRegistryIdentity
const resolved = api.resolvedSourceSpecs
const registered = api.isRegistryNode
const set = (...names) => new Set(names.map(name => ({ name, spec: '*' })))
const link = (name, flag = true) => ({ edgesIn: set(name), isRegistryDependency: flag })

t.test('identity sources and store consensus', t => {
  const base = { path: '/project/node_modules/.store/p', root: { path: '/project' } }
  t.equal(trusted({ ...base, edgesIn: null }), null)
  t.equal(trusted({ ...base, edgesIn: {} }), null)
  t.equal(trusted({ resolved: 'not-a-package', edgesIn: new Set() }), null)
  t.strictSame(api.trustedDisplay({}), { name: null, version: null })
  t.strictSame(api.trustedDisplay({ name: 'n', version: '3' }), { name: 'n', version: '3' })
  t.strictSame(api.trustedDisplay({ resolved: 'https://host/x/-/x-1.0.0.tgz', name: 'n' }),
    { name: 'x', version: '1.0.0' })
  const edges = new Set([{ name: 'bad name', spec: '1' }, { name: 'tar', spec: 'file:local.tgz' },
    { name: 'alias', spec: 'npm:x@1' }])
  t.strictSame(trusted({ edgesIn: edges }), { name: 'x', version: null })
  const stored = { ...base, edgesIn: set(), isRegistryDependency: false }
  t.equal(trusted(stored), null)
  stored.linksIn = new Set([link('x'), link('x')])
  t.strictSame(trusted(stored), { name: 'x', version: null })
  t.equal(registered(stored), true)
  stored.linksIn.add(link('y'))
  t.equal(trusted(stored), null)
  stored.linksIn.add(link('a', false))
  t.equal(registered(stored), false)
  t.equal(registered({ isInStore: true, isRegistryDependency: false }), false)
  t.equal(registered({ ...base, version: '1' }), true)
  t.equal(registered({ resolved: 'https://host/x/-/x-1.0.0.tgz' }), true)
  t.equal(registered({ isRegistryDependency: true }), true)
  t.end()
})

t.test('sources are ordered, deduplicated and never inferred without links', t => {
  const node = { path: '/p/a', realpath: '/p/real', root: { path: '/p' }, linksIn: new Set() }
  t.strictSame(resolved(node), [])
  node.linksIn.add({ resolved: 'file:target' })
  node.linksIn.add({ resolved: 'file:target' })
  node.linksIn.add({ resolved: '' })
  t.strictSame(resolved(node), ['file:target', '/p/real', '/p/a'])
  t.strictSame(resolved({ ...node, resolved: 'file:own' }), ['file:own'])
  t.strictSame(resolved({ ...node, isInStore: true }), [])
  t.strictSame(resolved({}), [])
  t.equal(api.isExactVersionDisjunction('1.0.0 || 2.0.0'), true)
  t.equal(api.isExactVersionDisjunction(false), false)
  t.end()
})
