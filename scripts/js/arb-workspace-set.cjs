'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arborist/lib/index.js')

const graph = mask => (Arborist, events) => {
  const arb = new Arborist({ packumentCache: {} })
  const record = (name, value, props) => {
    for (const field of props) {
      let current = value[field]
      Object.defineProperty(value, field, {
        get () { events.push(name + '.' + field); return current },
        set (next) { current = next },
      })
    }
    return value
  }
  const nodes = Array.from({ length: 9 }, (_, id) =>
    record(String(id), {
      isRoot: id === 0, isWorkspace: id === 1 || (id === 2 && !!(mask & 1)),
      extraneous: id === 7 || (id === 4 && !!(mask & 2)),
      isLink: id === 3, edgesOut: new Set(), edgesIn: new Set(), children: new Set(),
    }, ['isRoot', 'isWorkspace', 'extraneous', 'isLink', 'edgesOut', 'edgesIn', 'children', 'target']))
  const [root, a, b, link, shared, c, local, extra, later] = nodes
  link.target = local
  const edge = (from, to, type = 'prod') => {
    const e = record('e' + nodes.indexOf(from) + '-' + nodes.indexOf(to),
      { from, to, type }, ['from', 'to', 'type'])
    from.edgesOut.add(e)
    to?.edgesIn.add(e)
  }
  edge(root, a, 'workspace')
  edge(root, b, mask & 4 ? 'workspace' : 'prod')
  edge(root, mask & 8 ? shared : null)
  edge(a, mask & 16 ? null : link)
  edge(a, shared)
  edge(b, mask & 32 ? c : a)
  edge(c, mask & 64 ? link : shared)
  edge(local, mask & 128 ? b : c)
  edge(shared, mask & 256 ? b : c)
  if (mask & 512) {
    edge(b, local)
    edge(shared, root)
  }
  edge(extra, later)
  a.children.add(shared)
  a.children.add(extra)
  b.children.add(extra)
  c.children.add(local)
  root.realpath = '/r'
  if (!(mask & 1024)) {
    root.workspaces = new Map([['a', '/r/a'], ['b', '/r/p/b'], ['unloaded', '/r/c']])
  }
  root.inventory = new Map([['a', a], ['p/b', b]])
  events.length = 0
  const names = mask & 2048 ? ['b', 'a', 'unloaded', 'missing', 'b'] : ['a']
  const ids = values => [...values].map(item => {
    assert(nodes.includes(item))
    assert.notEqual(item, later)
    return nodes.indexOf(item)
  })
  const results = [ids(arb.workspaceNodes(root, names))]
  for (const group of [arb.workspaceDependencySet(root, names), arb.workspaceDependencySet(root, names, true),
    arb.excludeWorkspacesDependencySet(root)]) {
    assert(group instanceof Set)
    results.push(ids(group))
  }
  return results
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 4096; ++mask) {
    const { state } = await compare(graph(mask))
    assert.equal(state.error, undefined)
  }
  for (const value of [undefined, false, null, 'one', ['a'], ['a', 'b'], [1], [Symbol('x')]]) {
    await compare(Ctor => new Ctor().workspaceNodes({ workspaces: new Map() }, value))
  }
  for (const input of [[], 1, false, {}, ['absent', null], ['missing', {}], ['finish', 1, []],
    ['finish', [], [null]], ['finish', [1, 3], []], ['finish', [1], [0]], ['finish', [1], [3]],
    ['finish', [false], []], ['finish', [2], [1]]]) {
    const { state } = await protect(() => call('arb.workspaceSet', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-workspace-set', 'index', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
