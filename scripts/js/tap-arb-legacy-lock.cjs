'use strict'

const t = require('tap')
const path = require('node:path').resolve('project')
const { convert, get, remove } = require('../vnpm-adapter/workspaces/arb-legacy-lock.cjs')
const waiting = new Map()

t.test('old dependencies resolve at nearest ancestor, including linked parents', t => {
  const versions = [
    'file:./workspace', 'file:./workspace', '1.0.0', 'github:example/demo#main',
    'file:../x-1.2.3.tgz', 'file:../n.tgz', 'https://example.test/foo/-/foo-1.2.3.tgz',
    'https://example.test/x', 'npm:b@1.0.0', 'file:./n-1.0.0.tgz', 'bad spec!',
  ]
  const sub = { child: '*', missed: '*', outer: '^1', val: '2', second: '*' }
  const deps = { a: { version: versions[0], requires: sub, dependencies: {
    child: { version: '1.0.0', optional: true }, second: { optional: true },
  } }, b: { version: versions[1] }, outer: { version: '1.0.1', dev: true },
  val: { version: '2.0.0', bundled: true, resolved: 'https://example.test/val.tgz' },
  checked: { version: '2.0.0', integrity: 'old', bundled: true, resolved: 'https://example.test/val.tgz' },
  dev: { version: '1.0.0', requires: sub, dev: true },
  child: { version: '1.0.0', optional: true },
  optional: { version: '1.0.0', requires: sub, optional: true } }
  const state = { path, data: { name: 'r', packages: {}, dependencies: deps } }
  convert(state, { version: '1.0.0', dependencies: { a: 'file:./workspace' } })
  const packages = state.data.packages
  t.equal(packages[''].name, 'r')
  t.equal(packages[''].version, '1.0.0')
  t.strictSame(packages['node_modules/a'], { link: true, resolved: 'workspace' })
  t.strictSame(packages.workspace.optionalDependencies, { child: '*', second: '*' })
  t.strictSame(packages.workspace.devDependencies, { outer: '^1' })
  t.strictSame(packages.workspace.dependencies, { missed: '*', val: '2' })
  t.equal(packages['node_modules/dev'].dependencies.outer, '^1')
  t.equal(packages['node_modules/optional'].dependencies.child, '*')
  t.equal(packages['node_modules/val'].inBundle, true)
  t.equal(packages['node_modules/val'].resolved, deps.val.resolved)
  t.equal(packages['node_modules/checked'].resolved, deps.checked.resolved)
  t.equal(packages['node_modules/checked'].inBundle, true)
  for (const version of versions.slice(2)) {
    for (const integrity of [null, 'digest']) {
      const data = { packages: {}, dependencies: { n: { version, integrity } } }
      const item = get({ path, data }, waiting, null, 'node_modules/n')
      t.equal(item, data.packages['node_modules/n'])
      if (integrity) {
        t.equal(item.integrity, integrity)
      }
    }
  }
  t.end()
})

t.test('lazy lookup, flushing and deletion in both tables', t => {
  t.throws(() => get({ path }, waiting, null, ''), /run load/)
  const dep = { version: '1.0.0' }
  const state = { path, data: { packages: {}, dependencies: { p: { dependencies: { '@s/x': dep } } } } }
  const key = 'node_modules/p/node_modules/@s/x'
  t.strictSame(get(state, waiting, null, key), dep)
  waiting.set(key, true)
  t.equal(get(state, waiting, loc => { state.data.packages[loc] = dep }, key), dep)
  remove(state, waiting, key)
  t.notOk(waiting.has(key))
  t.strictSame(state.data.dependencies.p.dependencies, {})
  t.strictSame(state.data.packages, {})
  for (const missing of ['node_modules/y', 'node_modules/y/node_modules/z/node_modules/a']) {
    t.strictSame(get(state, waiting, null, missing), {})
    remove(state, waiting, missing)
  }
  const empty = { path, data: { packages: {} } }
  t.strictSame(get(empty, waiting, null, 'node_modules/b'), {})
  remove(empty, waiting, 'node_modules/z')
  t.end()
})
