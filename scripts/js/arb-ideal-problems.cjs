'use strict'

// npm/cli#8726 and #9249, test/arborist/build-ideal-tree.js.
// Both sides use the same public builder until the first queue visit.
// Watch the original consume the returned edges, stopping before placement.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-problems.cjs')
const original = old('@npmcli/arborist')
const names = Symbol.for('updateNames')
const root = { name: 'fixture', version: '1.0.0' }
const path = write(resolve('fixture'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
})

const visit = (probe, mask) => async (api, effects) => {
  const before = files(path)
  const arb = new original({ path, offline: true, save: !!(mask & 1), ignoreExtension: true })
  const state = { requests: new Set(), loadFailures: new Set(), requestedTreeMutation: !!(mask & 2) }
  const end = new Error('end of observation')
  const clock = (event, key) => {
    if (event === 'start' && key === 'idealTree:#root') {
      probe({ arb, state, node: arb.idealTree.target, api, mask, effects, end })
    }
  }
  process.on('time', clock)
  try {
    await assert.rejects(arb.buildIdealTree({ rm: state.requestedTreeMutation ? ['absent'] : [] }),
      e => e === end)
    return effects
  } finally {
    process.off('time', clock)
    assert.deepEqual(files(path), before)
  }
}

const select = ({ arb, state, node, api, mask, effects, end }) => {
  const edges = Array.from({ length: 16 }, (_, i) => {
    const target = {
      id: i, get isWorkspace () { effects.push(['ws', i]); return !!(mask & 32) && !!(i & 2) },
    }
    return {
      get name () { effects.push(['name', i]); return 'n' + i },
      get to () { effects.push(['to', i]); return i & 1 ? target : null },
      get valid () { effects.push(['valid', i]); return !!(i & 4) },
      get type () { effects.push(['type', i]); return i & 8 ? 'peerOptional' : 'prod' },
      get peerConflicted () { effects.push(['selected', i]); return true },
    }
  })
  arb[names] = mask & 64 ? ['n7', 'n13'] : []
  if (mask & 128) {
    arb.auditReport = {
      isVulnerable (to) { effects.push(['report', to.id]); return to.id >= 7 },
    }
  }
  if (mask & 16) {
    node.package.bundleDependencies = ['n0', 'n1', 'n9', 'n15']
  }
  let visited = false
  Object.defineProperties(node, {
    isProjectRoot: { get () { effects.push('project'); return !!(mask & 4) } },
    isWorkspace: { get () { effects.push('workspace'); return !!(mask & 8) } },
    edgesOut: { value: { values () {
      if (visited) {
        throw end
      }
      visited = true
      return edges.values()
    } } },
  })
  if (api === native) {
    for (const edge of api.problems(arb, state, node)) {
      assert.equal(edge.peerConflicted, true)
    }
    throw end
  }
}

const nearest = ({ arb, state, node, api, mask, effects, end }) => {
  arb.options.save = true
  arb[names] = mask & 1 ? ['p'] : []
  if (mask & 2) {
    arb.auditReport = { isVulnerable (to) { effects.push('report'); return !!(mask & 4) } }
  }
  let selected = null
  const candidate = (id, children, bundle, ok) => ({
    get name () { effects.push(['name', id]); return id === 0 ? 'other' : 'p' },
    get inDepBundle () { effects.push(['bundle', id]); return bundle },
    satisfies (e) {
      assert.equal(e, edge)
      effects.push(['check', id])
      if (ok) {
        selected = this
      }
      return ok
    },
    children,
  })
  const deep = candidate(3, [], false, !!(mask & 16))
  const first = candidate(1, [deep], !!(mask & 32), !!(mask & 64))
  const next = candidate(2, [], false, !!(mask & 128))
  const children = [candidate(0, [candidate(4, [], false, true)], false, true), first, next]
  if (mask & 8) {
    children.shift()
  }
  const parent = !!(mask & 256)
  const fallback = () => { effects.push('resolve'); throw end }
  const place = () => { effects.push('place'); throw end }
  const from = {
    resolveParent: parent && { children }, children: parent ? [] : children,
    get realpath () { return fallback() },
  }
  const edge = { from, name: 'p', valid: false, type: 'peerOptional', to: {} }
  Object.defineProperty(arb.options, 'force', { get: place })
  Object.defineProperty(node, 'edgesOut', { value: [edge] })
  if (api === native) {
    const match = api.shortcut(arb, state, edge, null)
    assert.equal(match, selected)
    return match ? place() : fallback()
  }
}

const tests = async (compare, protect) => {
  for (const op of [select, nearest]) {
    for (let i = 0; i < (op === select ? 256 : 512); i++) {
      const { state } = await compare(visit(op, i))
      assert(state.value)
    }
  }
  for (const input of [false, 0, [], {}, 'issue', ['eligible']]) {
    const { state } = await protect(() => call('arb.idealProblems', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-problems', 'ideal-problems', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
