'use strict'

const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { resolve } = require('./arb-spec.cjs')
const { problems, shortcut } = require('./arb-ideal-problems.cjs')
const create = require('./arb-ideal-candidate.cjs')
const Node = require('./arborist/lib/node.js')
const rules = call('arb.idealEdge', null)
const compare = new Intl.Collator('en').compare

const virtualRoot = (arb, state, source, reuse = false) => {
  if (choose(rules.cached, { reuse: () => reuse, known: () => state.virtualRoots.has(source) })) {
    return state.virtualRoots.get(source)
  }
  const root = new Node({
    path: source.realpath, sourceReference: source, installLinks: arb.installLinks,
    legacyPeerDeps: arb.legacyPeerDeps, overrides: source.overrides,
  })
  for (const child of source.children.values()) {
    if (child.isLink) {
      new Node({ path: child.realpath, sourceReference: child.target, root })
    }
  }
  state.virtualRoots.set(source, root)
  return root
}

// Parsing the advisory range precedes checking whether the first
// insertion already satisfies it. Each insertion can rewire both edges.
const resolver = (arb, state, loadPeers) => {
  const fromEdge = async (edge, given, advisory, required) => {
    const parent = given || virtualRoot(arb, state, edge.from)
    const primary = resolve(edge.name, edge.spec, edge.from.path)
    const first = await create(arb, state, edge.name, primary, parent, edge)
    const range = advisory && resolve(edge.name, advisory.spec, advisory.from.path)
    const retry = choose(rules.retry, { advisory: () => advisory, invalid: () => !advisory.valid })
    const second = retry ? await create(arb, state, edge.name, range, parent, advisory) : null
    const node = choose(rules.refine, { second: () => second, valid: () => edge.valid }) ? second : first
    node.parent = parent
    if (choose(rules.required, {
      primary: () => required.has(edge.from), regular: () => edge.type !== 'peerOptional',
      advisory: () => advisory, secondary: () => required.has(advisory.from),
      nonOptional: () => advisory.type !== 'peerOptional',
    })) {
      required.add(node)
    }
    state.peerSetSource.set(node, parent.sourceReference)
    if (choose(rules.skip, { global: () => arb.options.global, project: () => edge.from.isProjectRoot })) {
      return node
    }
    return loadPeers(arb, state, fromEdge, node, required)
  }
  return fromEdge
}

const collect = async (arb, state, node, fromEdge) => {
  const tasks = []
  const source = state.peerSetSource.get(node) || node
  for (const edge of problems(arb, state, node)) {
    if (edge.peerConflicted) {
      continue
    }
    const root = virtualRoot(arb, state, edge.peer ? source : node, true)
    const other = root.edgesOut.get(edge.name)
    const cached = choose(rules.available, { found: () => other, valid: () => other.valid }) && other.to
    const required = new Set([edge.from])
    const parent = edge.peer ? root : null
    const use = choose(rules.accept, { present: () => cached, satisfies: () => cached.satisfies(edge) })
    const existing = shortcut(arb, state, edge, use ? cached : null)
    const dep = existing || await fromEdge(edge, parent, null, required)
    tasks.push({ edge, dep })
  }
  return tasks.sort((left, right) => compare(left.edge.name, right.edge.name))
}

module.exports = { virtualRoot, resolver, collect }
