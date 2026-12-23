'use strict'

const t = require('tap')
const bins = require('../vnpm-adapter/workspaces/arb-node-bins.cjs')

t.test('bin path forms, manual sections, scopes and platform expansion', t => {
  const node = new (bins(false))()
  t.strictSame(node.binPaths, [])
  node.parent = {}
  node.path = '/project/node_modules/@s/pkg'
  node.package = { name: '@s/pkg', bin: 'app.js' }
  t.strictSame(node.binPaths, ['/project/node_modules/.bin/pkg'])
  node.package = { bin: 'app.js' }
  t.strictSame(node.binPaths, [])
  node.package = { bin: ['lib/a', 'lib/b'] }
  t.strictSame(node.binPaths, ['/project/node_modules/.bin/a', '/project/node_modules/.bin/b'])
  node.globalTop = true
  t.strictSame(node.binPaths, [])
  node.global = true
  node.path = '/opt/lib/node_modules/x'
  node.package = { bin: { x: 'bin', y: 1 }, man: ['doc/tool.1.gz', 'z.2'] }
  t.strictSame(node.binPaths, ['/opt/bin/x', '/opt/share/man/man1/tool.1.gz', '/opt/share/man/man2/z.2'])
  node.package.man.push(null)
  t.strictSame(node.binPaths, ['/opt/bin/x'])
  const man = ['tool.1', 'invalid', 'hidden.1']
  Object.defineProperty(man, 2, { get () { throw new Error('reached invalid manual tail') } })
  node.package.man = man
  t.strictSame(node.binPaths, ['/opt/bin/x'])
  node.package.man = []
  t.strictSame(node.binPaths, ['/opt/bin/x'])
  node.package.man = [1.2]
  t.throws(() => node.binPaths, TypeError)
  node.package = {}
  t.strictSame(node.binPaths, [])
  const win = Object.assign(new (bins(true))(), node, { package: { name: 'x', bin: 'x' } })
  t.strictSame(win.binPaths, ['/opt/lib/x', '/opt/lib/x.cmd', '/opt/lib/x.ps1'])
  t.end()
})
