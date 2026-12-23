'use strict'

const t = require('tap')
const { create, run, strict } = require('../vnpm-adapter/workspaces/arb-rebuild-scope.cjs')
const root = { name: 'root', isProjectRoot: true }
const target = { name: 'target' }
const leaf = { name: 'leaf' }
const link = { name: 'link', target, isLink: true }
const store = { name: 'store', target: leaf, isStoreLink: true, get isLink () { throw new Error('store') } }
const inventory = [store, link, root, target, leaf, store, link]

const scenario = (options = {}, change) => {
  const state = create()
  const first = state.queues
  const calls = []
  const arb = {
    options: { workspacesEnabled: true, workspaces: [], binLinks: true, ...options },
    loadActual: async () => ({ inventory }),
    workspaceDependencySet (tree, workspaces, include) {
      calls.push([tree.inventory === inventory, workspaces, include])
      return new Set([store, leaf])
    },
    excludeWorkspacesDependencySet: () => new Set([target]),
  }
  const ops = {
    collect: async (owner, job, nodes) => [...nodes],
    review: (owner, rows, type) => calls.push([type, ...rows.map(x => x.name)]),
    async queue (owner, job, nodes, type) {
      t.equal(owner, arb)
      t.equal(job, state)
      t.equal(job.queues === first, type === 'deps')
      calls.push([type, ...[...nodes].map(x => x.name)])
    },
    async script (owner, job, event) {
      t.strictSame(job.queues[event], [])
      calls.push(event)
      if (event === change) {
        owner.options.ignoreScripts = true
      }
    },
    async bins () { calls.push('bin') },
  }
  return { state, calls, arb, ops, go: input => run(arb, state, ops, input) }
}

t.test('strict link review precedes all dependency actions', async t => {
  const { go, calls, arb, state } = scenario({ strictAllowScripts: true })
  t.equal(strict(arb), true)
  t.equal(await go({ handleOptionalFailure: true }), undefined)
  t.equal(state.handleOptionalFailure, true)
  t.strictSame(calls, [
    ['links', 'link'], ['deps', 'root', 'leaf', 'store'], 'preinstall', 'bin', 'install', 'postinstall',
    ['links', 'link'], 'preinstall', 'prepare', 'bin', 'install', 'postinstall',
  ])
  const blocked = scenario({ strictAllowScripts: true })
  const cause = new Error('review failed')
  blocked.ops.review = () => { throw cause }
  t.equal(await blocked.go().catch(error => error), cause)
  t.strictSame(blocked.calls, [])
})

t.test('workspace filtering and disabled tasks', async t => {
  const local = scenario({ workspacesEnabled: false, binLinks: false })
  await local.go()
  t.strictSame(local.calls, [['deps', 'root', 'target'], 'preinstall', 'install', 'postinstall'])
  const named = scenario({ workspaces: ['a'], includeWorkspaceRoot: true, ignoreScripts: true })
  await named.go()
  t.strictSame(named.calls, [[true, ['a'], true], ['deps', 'leaf', 'store'], 'bin'])
  const skip = scenario({ binLinks: false, ignoreScripts: true })
  skip.arb.loadActual = () => { throw new Error('skipped') }
  await skip.go()
  t.strictSame(skip.calls, [])
})

t.test('explicit iterator, global targets and live event guards', async t => {
  const global = scenario({ global: true, ignoreScripts: true })
  await global.go({ nodes: inventory.values() })
  t.strictSame(global.calls, [['deps', 'root', 'target', 'leaf', 'store'], 'bin', ['links', 'link'], 'bin'])
  const once = scenario({}, 'install')
  await once.go({ nodes: [link] })
  t.strictSame(once.calls, [['deps'], 'preinstall', 'bin', 'install', 'postinstall', ['links', 'link'], 'bin'])
  const mutable = scenario()
  mutable.ops.script = async (arb, state, event) => {
    mutable.calls.push(event)
    if (mutable.calls.length === 7) {
      arb.options.ignoreScripts = true
    }
  }
  await mutable.go()
  t.strictSame(mutable.calls, [['deps', 'root', 'leaf', 'store'], 'preinstall', 'bin', 'install',
    'postinstall', ['links', 'link'], 'preinstall', 'bin'])
})
