'use strict'

const t = require('tap')
const policy = require('../vnpm-adapter/workspaces/arborist/lib/script-allowed.js')

t.test('precedence and unknown version inputs', t => {
  const node = { root: { path: '/root' }, isRegistryDependency: true,
    edgesIn: new Set([{ name: 'x', spec: '*' }]) }
  t.equal(policy(node, { x: true, 'x@1.0.0': false }), false)
  t.equal(policy(node, { 'x@1.0.0': false, x: true }), false)
  t.equal(policy(node, { x: 'yes' }), null)
  t.equal(policy(node, 'x'), null)
  t.equal(policy.matches(node, 'x@1.0.0'), undefined)
  t.equal(policy.matches(node, 'x@1.0.0', false), false)
  t.equal(policy.matches(node, 'x@1.0.0', true), true)
  t.equal(policy.matches(node, 'x@latest', true), false)
  t.equal(policy.getPolicySourceKey({ root: { path: '/p' }, realpath: '/p' }), null)
  t.equal(policy.getPolicySourceKey({ resolved: 'file:/p/p.tgz' }), 'file:/p/p.tgz')
  t.equal(policy.getPolicySourceKey({ root: { path: '/p' }, realpath: '/q', resolved: 'file:/q' }), 'file:../q')
  t.end()
})
