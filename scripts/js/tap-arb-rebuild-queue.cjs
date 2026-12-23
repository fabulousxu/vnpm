'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const { create } = require('../vnpm-adapter/workspaces/arb-rebuild-scope.cjs')
const { review, queue } = require('../vnpm-adapter/workspaces/arb-rebuild-queue.cjs')

const root = { path: resolve('root') }
const trash = Symbol.for('trashList')
const bundled = Symbol.for('bundledPayloadPaths')
const setup = (options = {}) => {
  const state = create()
  const arb = { options, [trash]: new Set(), [bundled]: new Set(), async [Symbol.for('checkBins')] () {} }
  const item = (name, scripts, extra) => {
    const location = 'node_modules/' + name
    const path = resolve(root.path, location)
    const node = {
      name, path, realpath: path, location, depth: 1, root, isRegistryDependency: true,
      resolved: 'https://registry.test/' + name + '/-/' + name + '-1.0.0.tgz',
      package: { scripts, gypfile: false, bin: { cmd: 'cli' } }, ...extra,
    }
    node.target ??= node
    return node
  }
  return { state, arb, item, build: (nodes, type = 'deps') => queue(arb, state, nodes, type) }
}

t.test('review-only permission is separate from actual queues', async t => {
  const { state, item, build } = setup({
    strictAllowScripts: true, strictAllowScriptsPolicy: { a: true, b: false }, allowScripts: { b: true },
  })
  const scripts = { install: 'printf i', prepare: 'printf p' }
  const a = item('a', scripts)
  const b = item('b', scripts)
  const c = item('c')
  await build([c, b, a])
  t.same(state.queues.bin.map(n => n.name), ['a', 'b', 'c'])
  t.equal(state.queues.install[0], b)
  t.same(state.queues.install.length, 1)
  t.equal(state.queues.prepare[0], b)
  t.same(state.queues.prepare.length, 1)
})

t.test('owner and bundled paths, including whole path components', async t => {
  const { state, item, build, arb } = setup({ strictAllowScripts: true, allowScripts: { x: true, xy: true } })
  const scripts = { postinstall: 'printf event' }
  const one = item('x', scripts)
  const two = item('xy', scripts)
  const local = item('local', scripts, { isWorkspace: true })
  const bundledChild = item('inside', scripts, { isWorkspace: true, inBundle: true })
  const listed = item('listed', scripts)
  arb.options.allowScriptsOwnerPaths = [listed.realpath]
  arb[bundled].add(one.path)
  await build([one, two, local, bundledChild, listed])
  t.same(state.queues.postinstall.map(n => n.name), ['local', 'xy'])
  t.equal(state.queues.bin.length, 5)
  const link = { isLink: true, target: item('stored', scripts, { isInStore: true }) }
  review(arb, [link], 'links')
  arb[trash].add(two.path)
  review(arb, [two], 'deps')
})

t.test('strict error includes only relevant events and unique source suggestions', async t => {
  const { arb, item, build, state } = setup({ strictAllowScripts: true })
  const pkg = item('local', { prepare: 'printf one' }, {
    resolved: 'file:./node_modules/local', name: '', isRegistryDependency: false,
  })
  review(arb, [pkg], 'deps')
  const relative = t.throws(() => review(arb, [pkg, pkg], 'links'), { code: 'ESTRICTALLOWSCRIPTS' })
  t.notMatch(relative.message, /Matching source policy keys/)
  // The installed source uses the absolute fetch path. Its display key
  // is relative to the root and is shown just once across two matches.
  pkg.resolved = 'file:' + pkg.realpath
  const error = t.throws(() => review(arb, [pkg, pkg], 'links'), { code: 'ESTRICTALLOWSCRIPTS' })
  t.match(error.message, /2 package\(s\)/)
  t.match(error.message, /node_modules\/local/)
  t.equal(error.message.split('file:./node_modules/local').length, 2)
  const refused = item('a', { preinstall: 'printf first', postinstall: 'printf last' })
  const cause = await build([refused]).catch(err => err)
  t.equal(cause.code, 'ESTRICTALLOWSCRIPTS')
  t.match(cause.message, /a@1\.0\.0/)
  t.notMatch(cause.message, /Matching source policy keys/)
  t.same(state.queues.bin, [])
  const named = item('named', { install: 'printf cmd' }, {
    resolved: 'file:./node_modules/named', isRegistryDependency: false,
  })
  t.throws(() => review(arb, [named], 'deps'), { code: 'ESTRICTALLOWSCRIPTS' })
  named.resolved = named.realpath
  const suggested = t.throws(() => review(arb, [named], 'deps'), { code: 'ESTRICTALLOWSCRIPTS' })
  t.match(suggested.message, /named: file:\.\/node_modules\/named/)
})

t.test('permission check uses the physical target', async t => {
  const { arb, state, item, build } = setup({ allowScripts: { pkg: true } })
  const pkg = item('pkg', { install: 'printf pkg' })
  const link = item('ref', {}, { isLink: true, target: pkg })
  await build([link], 'links')
  t.equal(state.queues.install[0], link)
  t.equal(state.queues.install.length, 1)
  arb[bundled].add(root.path)
  await build([link], 'links')
  t.equal(state.queues.install.length, 1)
  t.equal(state.queues.bin.length, 2)
})
