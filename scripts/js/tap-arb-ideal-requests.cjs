'use strict'

const t = require('tap')
const { join } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const requests = require('../vnpm-adapter/workspaces/arb-ideal-requests.cjs')
const resolved = Symbol.for('resolvedAdd')
const state = () => ({ requests: new Set(), depsQueue: [] })
const make = name => new Arborist.Node({
  path: join(process.cwd(), name), pkg: { name, dependencies: { a: '1', b: '1' } },
})

t.test('edits publish current edges and explicit DELETE objects', async t => {
  const tree = make('root')
  const arb = new Arborist({ idealTree: tree })
  const before = tree.edgesOut.get('a')
  const other = make('other')
  arb[resolved].push({ name: 'a', tree: other, rawSpec: '0' })
  const first = state()
  await requests(arb, first, { add: ['a@2', 'n@^1', 'a@3'], rm: ['a', 'b'] })
  t.equal(tree.edgesOut.has('b'), false)
  t.not(tree.edgesOut.get('a'), before)
  const [a, b, installed, n] = [...first.requests]
  t.equal(first.requests.size, 4)
  t.equal(a.from, tree)
  t.equal(b.from, tree)
  t.strictSame([a.name, a.action, b.name, b.action], ['a', 'DELETE', 'b', 'DELETE'])
  t.equal(installed, tree.edgesOut.get('a'))
  t.equal(n, tree.edgesOut.get('n'))
  t.equal(installed.rawSpec, '3')
  t.equal(first.depsQueue[0], tree)
  const second = state()
  await requests(arb, second, {})
  t.equal(tree.edgesOut.get('a'), installed)
  t.equal(second.requests.size, 2)
  t.equal(second.depsQueue[0], tree)
})

t.test('members begin together and the root runs last when selected', async t => {
  for (const includeWorkspaceRoot of [true, false]) {
    const tree = make('project')
    const a = make('one')
    const b = make('two')
    const arb = new Arborist({ idealTree: tree, workspaces: ['one', 'two'] })
    const chosen = [a, b]
    arb.workspaceNodes = (target, names) => {
      t.equal(target, tree)
      t.equal(names, arb.options.workspaces)
      arb.options.includeWorkspaceRoot = includeWorkspaceRoot
      return chosen
    }
    const s = state()
    await requests(arb, s, { add: ['q@^2'], rm: [] })
    t.equal(chosen.length, includeWorkspaceRoot ? 3 : 2)
    t.equal(s.requests.size, chosen.length)
    for (const [i, node] of chosen.entries()) {
      t.equal(s.depsQueue[i], node)
      t.equal([...s.requests][i], node.edgesOut.get('q'))
      t.equal(arb[resolved][i].tree, node)
    }
  }
})

t.test('global named updates and preexisting reports', async t => {
  const path = t.testdir({ node_modules: { q: {} } })
  const tree = make('prefix')
  const arb = new Arborist({ idealTree: tree, path, global: true })
  arb[Symbol.for('updateNames')] = ['q']
  arb.auditReport = new Map([['p', { nodes: [] }]])
  const s = state()
  await requests(arb, s, { add: [], rm: [] })
  t.equal(s.requests.size, 1)
  t.equal([...s.requests][0], tree.edgesOut.get('q'))
  t.equal(tree.package.dependencies.q, '*')
})
