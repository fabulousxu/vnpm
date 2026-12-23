'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const rules = call('arb.rebuildScope', null)

const strict = arb => choose(rules.strict, {
  strict: () => arb.options.strictAllowScripts,
  enabled: () => !arb.options.ignoreScripts,
  policy: () => !arb.options.dangerouslyAllowAllScripts,
})

const load = async arb => {
  const tree = await arb.loadActual()
  const selection = choose(rules.source, {
    disabled: () => !arb.options.workspacesEnabled, named: () => arb.options.workspaces.length,
  })
  if (selection === 'exclude') {
    const selected = arb.excludeWorkspacesDependencySet(tree)
    return tree.inventory.filter(node => choose(rules.keep, {
      member: () => selected.has(node), root: () => node.isProjectRoot,
    }))
  }
  if (selection === 'include') {
    const selected = arb.workspaceDependencySet(tree, arb.options.workspaces, arb.options.includeWorkspaceRoot)
    return tree.inventory.filter(node => selected.has(node))
  }
  return tree.inventory.values()
}

const split = (arb, nodes) => {
  const buckets = { deps: new Set(), links: new Set(), store: new Set() }
  for (const node of nodes) {
    const key = choose(rules.bucket, { store: () => node.isStoreLink, link: () => node.isLink })
    buckets[key].add(node)
  }
  const { deps, links, store } = buckets
  // Preserve first occurrence and defer target getters until the whole
  // iterator has been consumed. A global target still needs its own bins.
  for (const node of store) {
    deps.add(node)
  }
  if (!arb.options.global) {
    for (const node of links) {
      deps.delete(node.target)
    }
  }
  return { deps, links }
}

const queues = () => Object.fromEntries([...rules.links, ...rules.after, 'bin'].map(name => [name, []]))
const create = () => ({ queues: queues(), oldMeta: null })

const build = async (arb, state, ops, nodes, type) => {
  const timer = rules.timer + ':' + type
  process.emit('time', 'start', timer)
  await ops.queue(arb, state, nodes, type)
  for (const event of rules[type]) {
    if (!arb.options.ignoreScripts) {
      await ops.script(arb, state, event)
    }
  }
  if (arb.options.binLinks) {
    await ops.bins(arb, state)
  }
  if (!arb.options.ignoreScripts) {
    for (const event of rules.after) {
      await ops.script(arb, state, event)
    }
  }
  process.emit('time', 'end', timer)
}

const run = async (arb, state, ops, { nodes, handleOptionalFailure = false } = {}) => {
  if (choose(rules.skip, { ignore: () => arb.options.ignoreScripts, noBins: () => !arb.options.binLinks })) {
    return
  }
  state.handleOptionalFailure = handleOptionalFailure
  if (!nodes) {
    nodes = await load(arb)
  }
  process.emit('time', 'start', rules.timer)
  const { deps, links } = split(arb, nodes)
  if (strict(arb) && links.size) {
    ops.review(arb, await ops.collect(arb, state, links), 'links')
  }
  await build(arb, state, ops, deps, 'deps')
  if (links.size) {
    state.queues = queues()
    await build(arb, state, ops, links, 'links')
  }
  process.emit('time', 'end', rules.timer)
}

module.exports = { create, run, strict }
