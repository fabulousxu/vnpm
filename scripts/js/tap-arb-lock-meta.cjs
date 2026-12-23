'use strict'

const t = require('tap')
const { metadata, checkYarnLock, fieldValue, folderName } =
  require('../vnpm-adapter/workspaces/arb-lock-meta.cjs')
const { overrideResolves } = require('../vnpm-adapter/workspaces/arborist/lib/override-resolves.js')

t.test('metadata references, path aliases, omit and flags', t => {
  const base = '/tmp/vnpm-example'
  const node = { realpath: base + '/project', isLink: true }
  t.strictSame(metadata(node, base), { resolved: 'project', link: true })
  t.equal(folderName(''), false)
  t.equal(folderName('/foo/@bar/baz'), '@bar/baz')
  t.equal(overrideResolves('url', {}), 'url')
  t.equal(overrideResolves('url', { omitLockfileRegistryResolved: true }), undefined)
  t.equal(fieldValue({ license: {} }, 'license'), null)
  const pkg = { license: { type: 'BSD' }, dependencies: { a: '*' }, devDependencies: {}, bin: {} }
  const pkgNode = { package: pkg, realpath: node.realpath, path: base, name: 'project' }
  t.strictSame(metadata(pkgNode, base), { dependencies: pkg.dependencies, license: 'BSD' })
  Object.assign(pkgNode, { packageName: 'project', isTop: true, integrity: 'pkg', peer: true,
    devOptional: true, resolved: 'https://example.test/archive' })
  const row = metadata(pkgNode, base)
  t.strictSame(row, { dependencies: pkg.dependencies, license: 'BSD', devDependencies: {},
    integrity: 'pkg', resolved: pkgNode.resolved, peer: true, devOptional: true })
  t.equal(row.dependencies, pkg.dependencies)
  t.equal(row.devDependencies, pkg.devDependencies)
  pkgNode.isRegistryDependency = true
  pkgNode.extraneous = true
  pkgNode.name = 'alias'
  const omitted = metadata(pkgNode, base, { omitLockfileRegistryResolved: true })
  t.ok(Object.hasOwn(omitted, 'resolved'))
  t.strictSame(omitted, { dependencies: pkg.dependencies, license: 'BSD', name: 'project',
    devDependencies: {}, integrity: 'pkg', resolved: undefined, extraneous: true })
  t.end()
})

t.test('honor npm precedence and substitute exact, alias and nonregistry hints', t => {
  const resolved = 'https://registry.yarnpkg.com/x/-/x-1.2.3.tgz'
  const entry = { version: '1.2.3', resolved }
  const entries = new Map([['x@^1', entry], ['y', entry], ['*', entry], ['^2.0.0', entry]])
  const tree = { yarnLock: { entries } }
  t.equal(checkYarnLock({}, 'x@^1').raw, 'x@^1')
  t.equal(checkYarnLock({ ...tree, loadedFromDisk: true }, 'x@^1').raw, 'x@^1')
  t.equal(checkYarnLock(tree, 'z').raw, 'z')
  const options = {}
  t.equal(checkYarnLock(tree, 'x@^1', options).raw, 'x@1.2.3')
  t.strictSame(options, { resolved: 'https://registry.npmjs.org/x/-/x-1.2.3.tgz', integrity: undefined })
  t.equal(checkYarnLock(tree, 'y').raw, 'y@npm:x@1.2.3')
  t.equal(checkYarnLock(tree, '*').type, 'alias')
  t.equal(checkYarnLock(tree, '^2.0.0').type, 'alias')
  entry.version = 1
  t.equal(checkYarnLock(tree, 'y').type, 'alias')
  entry.resolved = 'https://example.test/y.tgz'
  t.equal(checkYarnLock(tree, 'y').fetchSpec, entry.resolved)
  entry.resolved = 7
  t.throws(() => checkYarnLock(tree, 'y'), TypeError)
  entry.resolved = undefined
  t.equal(checkYarnLock(tree, 'y').raw, 'y')
  t.end()
})
