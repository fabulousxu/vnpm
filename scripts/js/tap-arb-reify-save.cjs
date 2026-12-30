'use strict'

const t = require('tap')
const fs = require('node:fs')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const save = Symbol.for('saveIdealTree')
const names = Symbol.for('updateNames')
const all = Symbol.for('updateAll')
const added = Symbol.for('resolvedAdd')
const indent = Symbol.for('indent')

const make = (path, options = {}) => {
  const tree = { path, realpath: path, isTop: true, isRoot: true, package: {}, edgesOut: new Map() }
  const items = [tree, { resolveParent: null }, { resolveParent: {} }]
  tree.target = tree
  tree.inventory = { filter: fn => items.filter(fn) }
  const events = []
  tree.meta = { save: async opts => events.push(opts) }
  const arb = new Arborist({ path, idealTree: tree, offline: true, ...options })
  const add = (name, spec, version = '1.2.3', type = 'prod', pname = name) => {
    const child = { name, packageName: pname, version, resolveParent: tree, target: { version } }
    const edge = { from: tree, to: child, spec, type }
    child.edgesIn = [edge]
    items.push(child)
    tree.edgesOut.set(name, edge)
    arb[added].push({ name, tree })
    return edge
  }
  const raw = () => fs.readFileSync(resolve(path, 'package.json'), 'utf8')
  return { arb, tree, add, raw, events }
}

t.test('persist selected aliases and local / hosted sources in declaration order', async t => {
  const path = t.testdir({ 'package.json': '{\r\n\t"name": "app"\r\n}\r\n' })
  const { arb, tree, add, raw, events } = make(path)
  const declarations = {
    ws: 'file:ws', disk: 'file:../disk', g: 'github:org/lib#v2', alias: 'npm:lib@1',
    absent: 'file:missing', git: 'git+https://github.com/org/lib.git#v4',
    url: 'https://example.test/a.tgz', empty: '*', narrow: '1.2.x',
  }
  for (const [name, spec] of Object.entries(declarations)) {
    add(name, spec)
  }
  tree.edgesOut.get('ws').type = 'workspace'
  tree.edgesOut.get('absent').to = null
  tree.edgesOut.get('alias').to.packageName = 'lib'
  tree.edgesOut.get('empty').to.version = ''
  tree.package.dependencies = declarations
  tree.package[indent] = '\t'
  t.equal(await arb[save]({}), true)
  t.same(events, [{ format: '\t' }])
  t.equal(raw(), JSON.stringify({ name: 'app', dependencies: {
    absent: 'file:missing', alias: 'npm:lib@^1.2.3', disk: 'file:../disk', empty: '*', g: 'github:org/lib#v2',
    git: 'git+https://github.com/org/lib.git#v4', narrow: '1.2.x', url: 'https://example.test/a.tgz', ws: '^1.2.3',
  } }, null, '\t').replace(/\n/g, '\r\n') + '\r\n')
})

t.test('write multilingual groups in English order and retain ties and document formatting', async t => {
  const path = t.testdir({ 'package.json': '{\r\n\t"name": "app",\r\n\t"rating": 1.25\r\n}\r\n' })
  const { arb, tree, add, raw, events } = make(path)
  add('z', '*')
  tree.package = {
    dependencies: { z: '*', é: '1', 'e\u0301': '2', a: '3', e: '4' },
    devDependencies: { 'e\u0301': '5', é: '6', b: '7' },
  }
  t.equal(await arb[save]({}), true)
  t.equal(raw(), JSON.stringify({
    name: 'app',
    rating: 1.25,
    dependencies: { a: '3', e: '4', é: '1', 'e\u0301': '2', z: '^1.2.3' },
    devDependencies: { b: '7', 'e\u0301': '5', é: '6' },
  }, null, '\t').replace(/\n/g, '\r\n') + '\r\n')
  t.equal(events.length, 1)
})

t.test('selected updates exclude pins and retain compatible peer declarations', async t => {
  const path = t.testdir()
  const { arb, tree, add, raw, events } = make(path, { formatPackageLock: false })
  add('x', '1').to.edgesIn.unshift({ from: tree, get spec () { throw new Error('no spec') } }, { from: tree, spec: null })
  add('y', '=1.2.3')
  add('z', '*')
  tree.package = {
    devDependencies: { x: '1', y: '=1.2.3', z: '*' }, peerDependencies: { x: '>=1' },
    optionalDependencies: { x: '>3' }, bundleDependencies: ['x'],
  }
  arb[added] = []
  arb[names] = ['x', 'y']
  t.equal(await arb[save]({}), true)
  t.same(JSON.parse(raw()), {
    devDependencies: { x: '^1.2.3', y: '=1.2.3', z: '*' }, peerDependencies: { x: '>=1' },
    optionalDependencies: { x: '^1.2.3' }, bundleDependencies: ['x'],
  })
  t.same(events, [{ format: false }])
  arb[all] = true
  t.equal(await arb[save]({}), true)
  t.equal(JSON.parse(raw()).devDependencies.z, '^1.2.3')
  tree.package[indent] = ''
  t.equal(await arb[save]({ save: false }), true)
  t.equal(events.length, 3)
  arb[all] = false
  arb[names] = []
  arb[added] = [{ name: 'x', tree }]
  t.equal(await arb[save]({ saveType: 'dev' }), true)
  t.equal(JSON.parse(raw()).devDependencies.x, '^1.2.3')
})

t.test('production selection, explicit removals, no-op writes and failure boundaries', async t => {
  const path = t.testdir()
  const { arb, tree, add, raw } = make(path, { packageLock: false })
  tree.package = { dependencies: { a: '*' }, optionalDependencies: { a: '*' } }
  add('a', '*')
  t.equal(await arb[save]({ saveType: 'prod' }), true)
  t.same(JSON.parse(raw()), { dependencies: { a: '^1.2.3' } })
  const file = resolve(path, 'package.json')
  const stamp = () => fs.statSync(file, { bigint: true }).ctimeNs
  const before = stamp()
  t.equal(await arb[save]({ saveType: 'prod' }), true)
  t.equal(before, stamp())
  arb[added] = []
  Object.defineProperty(arb, 'explicitRequests', { value: [{ from: tree }] })
  tree.package = {}
  t.equal(await arb[save]({}), true)
  t.equal(raw(), '{}\n')
  t.equal(await arb[save]({ save: false }), false)
  for (const bad of ['null', '{']) {
    fs.writeFileSync(file, bad)
    await t.rejects(arb[save]({}), bad === 'null' ? /Can not update/ : /Invalid package.json/)
    t.equal(raw(), bad)
  }
})

t.test('empty workspace version uses wildcard', async t => {
  const { arb, tree, add, raw } = make(t.testdir())
  tree.package = { dependencies: { ws: 'file:./ws' } }
  add('ws', 'file:./ws', '', 'workspace')
  t.equal(await arb[save]({}), true)
  t.equal(JSON.parse(raw()).dependencies.ws, '*')
})

t.test('preserve an independent parser failure and the original bytes', async t => {
  const path = t.testdir({ 'package.json': '{}\n' })
  const { arb, tree, add, raw, events } = make(path)
  tree.package = { dependencies: { a: '*' } }
  add('a', '*')
  const failure = new Error('transport failed')
  const inject = require('./fixtures/vnpm-inject.cjs')
  const bad = inject('arb-reify-save.cjs', { 'arb-lock-document.cjs': { parse: () => { throw failure } } })
  t.equal(await bad(arb, {}).catch(e => e), failure)
  t.equal(raw(), '{}\n')
  t.same(events, [])
})

t.test('an explicit save can fail after the selected field is changed but before either write', async t => {
  const { arb, tree, add, raw, events } = make(t.testdir({ 'package.json': '{}\n' }))
  tree.package = { dependencies: { a: '*' }, devDependencies: { a: '*' }, optionalDependencies: { a: '*' } }
  add('a', '*')
  const failure = new Error('type changed')
  const reads = []
  const result = arb[save]({
    get saveType () {
      reads.push(tree.package.devDependencies.a)
      if (reads.length === 3) {
        throw failure
      }
      return reads.length === 1 ? 'prod' : 'dev'
    },
  })
  t.equal(await result.catch(e => e), failure)
  t.same(reads, ['*', '*', '^1.2.3'])
  t.same(tree.package, {
    dependencies: { a: '*' }, devDependencies: { a: '^1.2.3' }, optionalDependencies: { a: '*' },
  })
  t.equal(raw(), '{}\n')
  t.same(events, [])
})
