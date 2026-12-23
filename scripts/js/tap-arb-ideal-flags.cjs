'use strict'

const t = require('tap')
const { Node, Shrinkwrap } = require('../vnpm-adapter/workspaces/arborist/lib/index.js')
const { fix, failures, prune } = require('../vnpm-adapter/workspaces/arb-ideal-flags.cjs')
const path = process.cwd()

t.test('reset and pruning are independent', t => {
  const root = new Node({ path, pkg: { name: 'project', dependencies: { p: '*' } } })
  const meta = new Shrinkwrap({ path })
  meta.reset()
  meta.loadedFromDisk = true
  root.meta = meta
  const p = new Node({ name: 'p', parent: root, pkg: { version: '1.0.0' } })
  const q = new Node({ name: 'q', parent: root, pkg: { version: '1.0.0' } })
  const arb = { idealTree: root }
  fix(arb, { mutateTree: true, prune: false })
  t.equal(p.extraneous, false)
  t.equal(q.extraneous, true)
  t.equal(q.parent, root)
  arb[Symbol.for('flagsSuspect')] = true
  fix(arb, { mutateTree: false, prune: true })
  t.equal(q.parent, null)
  t.equal(p.parent, root)
  const invalid = { loadedFromDisk: true }
  t.throws(() => { root.meta = invalid }, { message: 'meta.add is not a function' })
  t.equal(root.meta, invalid)
  t.end()
})

t.test('disable failures in order up to the first mandatory error', t => {
  const optional = () => ({ edgesIn: new Set(), edgesOut: new Map(), optional: true })
  const bad = new Error('required')
  const a = optional()
  const b = optional()
  t.throws(() => failures({ loadFailures: [a, { errors: [bad] }, b] }), bad)
  t.equal(a.inert, true)
  t.equal(b.inert, undefined)
  t.end()
})

t.test('explicit prune delegates to reify after workspace exclusions', async t => {
  const events = []
  const nodes = [{ parent: null }, { parent: {} }, { parent: {}, inert: true },
    { parent: {}, isProjectRoot: true }, { parent: {} }]
  const arb = {
    options: { a: 'before' },
    async buildIdealTree (opts) {
      events.push(['build', opts.a])
      this.idealTree = { inventory: nodes }
    },
    excludeWorkspacesDependencySet () { return new Set([nodes[1]]) },
    [Symbol.for('addNodeToTrashList')] (node) { events.push(['trash', nodes.indexOf(node)]) },
    reify (opts) { events.push(['reify', opts.a]); return 7 },
  }
  t.equal(await prune(arb, { a: 'now' }), 7)
  t.strictSame(events, [['build', 'now'], ['trash', 4], ['reify', 'now']])
  arb.options.workspacesEnabled = true
  t.equal(await prune(arb), 7)
  t.strictSame(events.slice(3), [['build', 'before'], ['reify', 'before']])
})
