'use strict'

const t = require('tap')
const Node = require('../vnpm-adapter/workspaces/arborist/lib/node.js')
const Link = require('../vnpm-adapter/workspaces/arborist/lib/link.js')
const calc = require('../vnpm-adapter/workspaces/arborist/lib/calc-dep-flags.js')
const select = require('../vnpm-adapter/workspaces/arb-query-plan.cjs')(() => ({}))

t.test('local selectors keep identity, nested scope and deduplication', async t => {
  const root = new Node({ path: '/p', pkg: { dependencies: { a: '2', b: '*', missing: '2' },
    devDependencies: { c: '*' }, private: true, bundleDependencies: ['a'] } })
  const a = new Node({ parent: root, name: 'a', pkg: { name: 'alias', version: '1.2.0', dependencies: { c: '*' } } })
  const c = new Node({ parent: root, name: 'c', pkg: { name: 'c', version: '1.2.3', dependencies: { a: '1' } } })
  root.workspaces = new Map([['b', '/p/b']])
  const b = new Node({ root, path: '/p/b', pkg: { name: 'b', version: '1.2.3' } })
  const link = new Link({ name: 'b', parent: root, target: b })
  const unused = new Node({ parent: root, name: 'extra' })
  calc(root)
  t.equal((await select(root, '#a, #alias, #a'))[0], a)
  t.equal((await select(root, '#a, #alias, #a')).length, 1)
  t.equal((await select(c, ':scope'))[0], c)
  t.equal((await select(c, ':root'))[0], root)
  t.equal((await select(c, ':scope > #a'))[0], a)
  t.equal((await select(root, ':root > :has(> #c)'))[0], a)
  t.equal((await select(root, '#a ~ #c'))[0], c)
  t.equal((await select(root, ':is(#c, #a):not(#c)'))[0], a)
  t.equal((await select(root, ':missing'))[0].queryContext.missing, true)
  t.equal((await select(root, ':extraneous'))[0], unused)
  t.equal((await select(root, ':invalid'))[0], a)
  t.equal((await select(root, ':private'))[0], root)
  t.ok((await select(root, ':root > :link')).includes(link))
  t.ok((await select(root, ':root > :link')).includes(b))
  t.ok((await select(root, ':type(registry)')).includes(c))
  t.ok((await select(root, ':type(range)')).includes(c))
  t.ok((await select(root, ':type()')).includes(c))
  t.ok((await select(root, ':deduped')).includes(c))
  t.ok((await select(root, ':empty')).includes(b))
  t.ok((await select(root, '.bundled')).includes(a))
  t.ok((await select(root, '.workspace')).includes(link))
  t.ok((await select(root, '.prod')).includes(root))
  t.ok((await select(root, '.dev')).includes(c))
  t.equal(unused.optional, true)
  t.strictSame(await select(root, '.optional'), [unused])
  unused.optional = false
  t.strictSame(await select(root, '.optional'), [])
  unused.optional = true
  t.strictSame(await select(root, '.optional'), [unused])
  b.isInStore = true
  t.notOk((await select(root, ':root > :link')).includes(b))
  b.isInStore = false
  const extra = new Node({ parent: a, name: 'inner', pkg: { name: 'inner', version: '1.0.0' } })
  a.package = { ...a.package, dependencies: { ...a.package.dependencies, inner: '*' } }
  t.equal((await select(root, ':root #inner'))[0], extra)
  t.strictSame(await select(root, ':overridden'), [])
  t.strictSame(await select(root, '#none *'), [])
  t.strictSame(await select(root, ':root, > #none').then(r => r.map(n => n.path)), ['/p'])
  t.strictSame(await select(root, ''), [])
  await t.rejects(select(root, 1), TypeError)
  await t.rejects(select(root, '.unsupported'), { code: 'EQUERYNODEPTYPE' })
})

t.test('descendants through top and inbound links', async t => {
  const root = { location: '', name: 'r', edgesIn: new Set(), linksIn: new Set() }
  const top = { location: 'top', name: 'top', isTop: true, resolveParent: root,
    edgesIn: new Set(), linksIn: new Set(), package: {} }
  const leaf = { location: 'leaf', name: 'leaf', edgesIn: new Set(), linksIn: new Set(), package: {} }
  root.package = {}
  root.root = root
  root.inventory = new Set([root, top, leaf])
  leaf.linksIn.add({ edgesIn: [{ from: root }], linksIn: [] })
  t.equal((await select(root, '#r *'))[0], leaf)
  const other = { name: 'other', package: {}, location: 'other', edgesIn: [{ from: root }], linksIn: [] }
  root.inventory.add(other)
  top.resolveParent = other
  t.ok((await select(root, '#r *')).includes(top))
  t.ok((await select(root, ':root *', {})).includes(other))
})

t.test('nested missing results retain separate selector identities', async t => {
  const root = new Node({ path: '/p', pkg: { dependencies: { missing: '^1' } } })
  const results = await select(root, ':is(:missing, :missing)')
  t.equal(results.length, 2)
  const [first, second] = results
  t.not(first, second)
  t.strictSame(first.pkg, { name: 'missing', version: '^1' })
  t.equal(first.type, 'pseudo')
  t.equal(first.constructor, second.constructor)
  t.equal(first.length, 0)
  t.equal(String(first), '')
  t.ok(first.edgesIn.has(root.edgesOut.get('missing')))
  first.value = ':is'
  first.spaces.before = ' '
  first.nodes.push('a', 'b')
  t.equal(first.length, 2)
  t.equal(String(first), ' :is(a,b)')
  t.equal(String(second), '')
  await t.rejects(select(root, ':is(:missing):deduped'), {
    message: "Cannot read properties of undefined (reading 'edgesIn')",
  })
})
