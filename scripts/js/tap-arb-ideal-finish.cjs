'use strict'

const t = require('tap')
const finish = require('../vnpm-adapter/workspaces/arb-ideal-finish.cjs')
const PackageExtensions = require('../vnpm-adapter/workspaces/arborist/lib/package-extensions.js')

t.test('one workspace target, selector, member package and extension file', async t => {
  const realpath = t.testdir({ '.npm-extension.cjs': 'throw new Error("must not be loaded")' })
  const node = { name: 'a', version: '1.0.0', package: { packageExtensions: {} },
    isWorkspace: true, realpath, shouldOmit: () => false }
  const inventory = [{ ...node, isLink: true }, node, { ...node, name: 'b', package: {}, isProjectRoot: true }]
  const arb = { options: {}, idealTree: { inventory, package: {} } }
  const packageExtensions = new PackageExtensions({ a: { dependencies: { x: '1' } } })
  const calls = []
  const log = (...args) => calls.push(args)
  process.on('log', log)
  try {
    await finish(arb, { packageExtensions }, {})
    t.strictSame(calls, [
      ['warn', 'packageExtensions', '"packageExtensions" in workspace a is ignored; it is only honored at the workspace root'],
      ['warn', 'packageExtensions', 'selector matches workspace package a@1.0.0; edit its package.json directly instead of using packageExtensions'],
      ['warn', 'npm-extension', '".npm-extension" in workspace a is ignored; it is only honored at the workspace root'],
    ])
    calls.length = 0
    await finish(arb, {}, { rm: ['a'] })
    t.strictSame(calls, [
      ['warn', 'npm-extension', '".npm-extension" in workspace a is ignored; it is only honored at the workspace root'],
    ])
    calls.length = 0
    node.package.patchedDependencies = { a: 'x' }
    await t.rejects(finish(arb, { packageExtensions }, {}), { code: 'EPATCHWORKSPACE' })
    node.package.os = 'unsupported'
    await t.rejects(finish(arb, { packageExtensions }, {}), { code: 'EBADPLATFORM' })
    t.strictSame(calls, [])
  } finally {
    process.off('log', log)
  }
})
