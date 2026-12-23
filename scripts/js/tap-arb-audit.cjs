'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')

t.test('both workspace callbacks run, with exclusion last', async t => {
  const path = t.testdir()
  const arb = new Arborist({ path, workspaces: ['a'], includeWorkspaceRoot: true, offline: true })
  const root = new Arborist.Node({ path, pkg: { name: 'test' } })
  const calls = []
  const filter = new Set([root])
  arb.loadVirtual = async () => root
  arb.workspaceDependencySet = (tree, names, include) => {
    t.equal(tree, root)
    t.equal(names, arb.options.workspaces)
    t.equal(include, true)
    calls.push('members')
    return new Set()
  }
  arb.excludeWorkspacesDependencySet = tree => {
    t.equal(tree, root)
    calls.push('exclude')
    return filter
  }
  const report = await arb.audit({ workspacesEnabled: false })
  t.equal(report.filterSet, filter)
  t.equal(report.tree, root)
  t.equal(arb.auditReport, report)
  t.same(calls, ['members', 'exclude'])
})

t.test('a rejected virtual read does not retry or start installation', async t => {
  const arb = new Arborist({ path: t.testdir(), offline: true })
  const error = new Error('missing lock')
  arb.loadVirtual = async () => { throw error }
  arb.loadActual = () => t.fail('unexpected load')
  arb.reify = () => t.fail('unexpected install')
  t.equal(await arb.audit({ fix: true }).catch(e => e), error)
})
