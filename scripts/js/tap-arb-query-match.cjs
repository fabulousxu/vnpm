'use strict'

const t = require('tap')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')
const filters = require('../vnpm-adapter/workspaces/arb-query-match.cjs')
const select = require('../vnpm-adapter/workspaces/arb-query-plan.cjs')(() => filters)

t.test('attributes, semver and path selectors', async t => {
  const root = new Node({ path: '/p', pkg: { name: 'root', version: '1.2.3', tags: ['A', 'B'],
    nested: [[{ a: { b: 'x' } }]], size: 10, flag: true, engines: { node: '>=18' } } })
  const child = new Node({ parent: root, name: 'a',
    pkg: { name: 'a', version: '2.0.0', engines: { node: '^20.1.0' } } })
  const paths = async query => (await select(root, query)).map(n => n.path)
  for (const q of ['[flag]', '[tags=b i]', '[size=10]', ':attr(nested,:attr(a,[b=x]))', ':semver(^1)',
    ':semver(19.0.0, :attr(engines,[node]))', ':semver(19.0.0, :attr(engines,[node^=">="]))']) {
    t.strictSame(await paths(q), ['/p'], q)
  }
  for (const q of ['[flag=true]', ':attr(missing,[name])', ':semver(3,[version])',
    ':semver(1, :attr(absent,[version]))']) {
    t.strictSame(await paths(q), [], q)
  }
  root.package.tags.unshift(null)
  t.strictSame(await paths('[tags=b i]'), ['/p'])
  t.strictSame(await paths(':root[tags=""]'), [])
  t.strictSame(await paths('[tags=""]'), [child.path])
  t.strictSame(await paths(':path(**/a)'), [child.path])
  t.strictSame(await paths(':path()'), ['/p', child.path])
  t.strictSame(await paths(':semver()'), ['/p', child.path])
  await t.rejects(select(root, ':semver(bad)'), { code: 'EQUERYINVALIDSEMVER' })
  await t.rejects(select(root, ':semver(1.0.0,[version],other)'), { code: 'EQUERYINVALIDOPERATOR' })
})
