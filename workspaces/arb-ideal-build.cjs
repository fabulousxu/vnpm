'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { isRegistryResolvedTarball, registryResolved } = require('./arborist/lib/registry-resolved.js')
const { resolver, collect } = require('./arb-ideal-edge.cjs')
const peers = require('./arb-ideal-peers.cjs')
const { place } = require('./arb-ideal-placement.cjs')
const links = require('./arb-ideal-links.cjs')
const step = arg => call('arb.idealBuild', arg)
const rules = step(null)
const timer = location => step(location ? String(location) : '')

const unpack = async (arb, state, node) => {
  const Arborist = arb.constructor
  const options = { ...arb.options }
  await state.withTmp(arb.cache, options, async path => {
    const registry = isRegistryResolvedTarball(node, arb.options)
    const resolved = registryResolved(node.resolved, arb.options)
    const origin = choose(rules.registry, { registry: () => registry })
    await state.extract(resolved, path, {
      ...options, Arborist, resolved, integrity: node.integrity,
      ...(origin === 'registry' ? { allowRemote: rules.allow, replaceRegistryHost: rules.keep } : {}),
    })
    await new Arborist({ ...arb.options, path }).loadActual({ root: node, ignoreMissing: true })
  })
}

const drain = async (arb, state) => {
  const fromEdge = resolver(arb, state, peers)
  for (;;) {
    if (state.currentDep) {
      const { location, name } = state.currentDep
      process.emit('time', 'end', timer(location))
      arb.finishTracker(rules.tracker, name, location)
      state.currentDep = null
    }
    if (!state.depsQueue.length && !links(arb, state)) {
      return
    }
    const node = state.depsQueue.pop()
    const deps = node.package.bundleDependencies
    const bundled = choose(rules.bundled, {
      defined: () => deps, array: () => Array.isArray(deps), nonempty: () => deps.length,
    })
    if (choose(rules.skip, {
      seen: () => state.depsSeen.has(node), removed: () => node.root !== arb.idealTree,
    })) {
      continue
    }
    state.depsSeen.add(node)
    state.currentDep = node
    process.emit('time', 'start', timer(node.location))
    if (choose(rules.open, {
      complete: () => state.complete, nonRoot: () => node !== arb.idealTree,
      resolved: () => node.resolved, bundled: () => bundled, active: () => !node.inert,
    })) {
      await unpack(arb, state, node)
    }
    const tasks = await collect(arb, state, node, fromEdge)
    await place(arb, state, node, tasks)
  }
}

module.exports = (arb, state) => {
  process.emit('time', 'start', rules.start)
  const tree = arb.idealTree.target
  tree.assertRootOverrides()
  state.depsQueue.push(tree)
  process.emit('log', 'silly', rules.tracker, rules.action)
  arb.addTracker(rules.tracker, tree.name, '')
  return drain(arb, state).then(() => {
    process.emit('time', 'end', rules.start)
  })
}
