'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const { collect, settle } = require('../vnpm-adapter/workspaces/arb-rebuild-set.cjs')
const { create } = require('../vnpm-adapter/workspaces/arb-rebuild-scope.cjs')
const trash = Symbol.for('trashList')
const check = Symbol.for('checkBins')
const setup = (dir, version = 3) => {
  const calls = []
  const arb = { options: {}, [trash]: new Set(), async [check] (node) { calls.push(node.name) } }
  const root = { meta: { loadedFromDisk: true, originalLockfileVersion: version } }
  const state = create()
  const item = (name, pkg = {}, extra) => {
    const node = {
      name, path: resolve(dir, name), depth: 1, package: pkg, root, children: new Map(), ...extra,
    }
    node.target ??= node
    return node
  }
  const scan = (...nodes) => collect(arb, state, nodes)
  return { arb, state, calls, item, scan }
}

t.test('refresh copies scripts, keeps identity and tests native defaults once', async t => {
  const dir = t.testdir({
    x: { 'package.json': JSON.stringify({ name: 'ignored', scripts: { install: 'printf local', bad: 1 } }) },
    y: { 'package.json': 'incomplete', 'binding.gyp': '{}' },
    z: { 'binding.gyp': '{}' },
  })
  const { item, scan, state, calls } = setup(dir, 1)
  const target = item('outside', { name: 'saved' })
  const x = item('x', { bundleDependencies: [] }, { target })
  const y = item('y', { bin: { y: 'cmd' } })
  const z = item('z', { gypfile: false })
  const ready = await scan(y, z, x)
  t.equal(ready.length, 2)
  t.equal(ready[0], x)
  t.equal(ready[1], y)
  t.equal(x.package.scripts, target.package.scripts)
  t.strictSame(target.package, { name: 'saved', scripts: { install: 'printf local' } })
  t.strictSame(y.package.scripts, { install: 'node-gyp rebuild' })
  t.strictSame(calls, ['y'])
  t.strictSame(z.package.scripts, {})
  t.equal(state.oldMeta, true)
})

t.test('postorder, repeated children, cycles and removals', async t => {
  const { item, scan, arb } = setup(t.testdir())
  const marker = { scripts: { preinstall: 'printf marker' } }
  const x = item('x', { ...marker, bundleDependencies: ['z'] }, { depth: 0 })
  const y = item('y', marker, { inBundle: true, depth: 2 })
  const z = item('z', marker, { inBundle: true })
  const out = item('out', marker)
  x.children.set('z', z).set('y', y).set('out', out)
  y.children.set('z', z)
  z.children.set('y', y)
  const order = []
  for (const n of [x, y, z]) {
    const pkg = n.package
    Object.defineProperty(n, 'package', { get () { order.push(n.name); return pkg } })
  }
  t.strictSame((await scan(x)).map(n => n.name), ['x', 'z', 'y'])
  t.strictSame(order, ['x', 'x', 'y', 'z'])
  arb[trash].add(z.path)
  t.strictSame((await scan(x)).map(n => n.name), ['x', 'y'])
  arb.options.rebuildBundle = false
  t.strictSame((await scan(x, item('link', {}, { target: z }))).map(n => n.name), ['x'])
})

t.test('marked repeat reserves one read and unavailable files yield no actions', async t => {
  const { item, scan, arb } = setup(t.testdir())
  const subject = item('missing', {}, { hasInstallScript: true })
  let writes = 0
  Object.defineProperty(subject.package, 'scripts', { set () { ++writes } })
  t.strictSame(await scan(subject, subject), [])
  t.equal(writes, 2, 'one refresh writes both aliases')
  const blocked = item('blocked', { bin: { c: 'cli' }, gypfile: false })
  const cause = new Error('bin check')
  arb[check] = async () => { throw cause }
  t.equal(await scan(blocked).catch(error => error), cause)
})

t.test('all tasks settle before propagating the first rejection by input order', async t => {
  const first = Promise.withResolvers()
  const second = Promise.withResolvers()
  const last = Promise.withResolvers()
  const a = new Error('first')
  let returned = false
  const pending = settle([first.promise, second.promise, last.promise])
    .catch(error => { returned = true; return error })
  second.reject(new Error('second'))
  first.reject(a)
  await new Promise(resolve => setImmediate(resolve))
  t.equal(returned, false)
  last.resolve()
  t.equal(await pending, a)
})
