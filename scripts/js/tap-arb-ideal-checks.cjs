'use strict'

const t = require('tap')
const { check } = require('../vnpm-adapter/workspaces/arb-ideal-checks.cjs')
const node = (pkg, flags = {}) => ({
  package: pkg, edgesIn: new Set(), edgesOut: new Map(),
  shouldOmit: omit => omit.has('dev'), ...flags,
})
const test = (nodes, options = {}) => check({
  idealTree: { inventory: nodes }, options: { nodeVersion: '1.0.0', ...options },
})

t.test('strict engine, alternate engine and required platform', t => {
  const pkg = { _id: 'p@1', engines: { node: '>=2' } }
  const n = node(pkg)
  const opts = { engineStrict: true }
  t.throws(() => test([n], opts), { code: 'EBADENGINE', required: pkg.engines })
  t.equal(test([n], { ...opts, omit: ['dev'] }), undefined)
  const calls = []
  const log = (...args) => calls.push(args)
  process.on('log', log)
  try {
    test([n])
  } finally {
    process.off('log', log)
  }
  t.strictSame(calls, [['warn', 'EBADENGINE', 'Unsupported engine', {
    package: 'p@1', required: pkg.engines, current: { node: '1.0.0', npm: undefined },
  }]])
  n.isRoot = true
  pkg.devEngines = {}
  t.equal(test([n], opts), undefined)
  pkg.os = 'target'
  t.throws(() => test([n], { ...opts, os: 'target' }), { code: 'EBADPLATFORM' })
  t.equal(test([n], { ...opts, force: true }), undefined)
  t.end()
})

t.test('optional failure, shared child and repeated checks', t => {
  const root = node({}, { optional: true })
  const a = node({ os: ['alt'] }, { optional: true })
  const other = node({}, { optional: true })
  const child = node({}, { optional: true })
  const bind = (from, to) => {
    const edge = { from, to }
    from.edgesOut.set(to, edge)
    to.edgesIn.add(edge)
  }
  bind(root, a)
  bind(a, child)
  bind(other, child)
  test([root, a, child], { os: 'alt' })
  t.equal(a.inert, undefined)
  test([a, root, child], { os: 'other', force: true, engineStrict: true })
  t.equal(a.inert, true)
  t.equal(root.inert, true)
  t.equal(child.inert, undefined)
  const internal = Object.assign(new Error('unavailable'), { code: 'EAPIPROCESS' })
  Object.defineProperty(root, 'package', { get () { throw internal } })
  t.equal(test([root]), undefined)
  root.inert = false
  t.throws(() => test([root]), internal)
  root.optional = false
  t.throws(() => test([root]), internal)
  t.end()
})
