'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arb-node-explain.cjs')

// test/node.js, explain yourself. Follow object references as well as
// property names and messages. The two copies have unrelated constructors.
const describe = value => {
  const ids = new Map()
  const visit = obj => {
    if (!obj || typeof obj !== 'object') {
      return [typeof obj, obj]
    }
    if (ids.has(obj)) {
      return ['ref', ids.get(obj)]
    }
    ids.set(obj, ids.size)
    return [ids.get(obj), obj instanceof Error ? [obj.name, obj.message] : obj.constructor.name,
      Object.keys(obj).map(key => [key, visit(obj[key])])]
  }
  return visit(value)
}
const scenario = (mask, context) => (C, effects) => {
  const create = (id, fields) => Object.create(C.prototype,
    Object.fromEntries(Object.entries({
      name: 'local-' + id, packageName: id, package: { name: id, version: '1' },
      location: id, path: '/project/' + id, isProjectRoot: false, isTop: false,
      isWorkspace: false, errors: [], linksIn: new Set(), edgesIn: new Set(), ...fields,
    }).map(([key, value]) => [key, { value, writable: true, configurable: true, enumerable: true }])))
  const root = create('root', { isTop: true, isProjectRoot: true })
  Object.defineProperty(root, 'root', { value: root })
  const node = create('primary', {
    root, isTop: !!(mask & 1), isProjectRoot: !!(mask & 2),
    packageName: (mask & 4) ? null : 'primary', errors: mask & 8 ? [new Error('test')] : [],
    package: mask & 16 ? {} : { name: 'primary', version: '2' }, isWorkspace: !!(mask & 32),
  })
  const child = create('child', { root })
  const link = create('link', { root })
  const source = create('source', { root, isProjectRoot: true })
  if (context & 1) {
    node.sourceReference = source
  }
  if (context & 2) {
    root.sourceReference = source
  }
  const edge = (from, id, valid) => ({
    get valid () { effects.push(['valid', id]); return valid },
    get from () { effects.push(['from', id]); return from },
    explain (path) {
      effects.push(['visited', id, path.map(n => n.location)])
      if (context & 4) {
        node.edgesIn.clear()
      }
      return { id, from: from.explain(null, path) }
    },
  })
  node.edgesIn.add(edge(root, 'root', false))
  node.edgesIn.add(edge(child, 'via', !!(mask & 64)))
  child.edgesIn.add(edge(node, 'cycle', true))
  if (mask & 128) {
    node.linksIn.add(link)
    link.linksIn.add(node)
  }
  const path = context & 8 ? [child, node] : []
  const first = node.explain(mask & 256 ? edge(root, 'single', true) : null, path)
  const next = node.explain()
  assert.equal(next, first)
  return describe([first, next, link.explain(), node.package, node.errors, path.map(n => n.location)])
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 512; mask++) {
    for (let context = 0; context < 16; context++) {
      await compare(scenario(mask, context))
    }
  }
  for (const data of [0, false, [], {}, ['stop']]) {
    const { state } = await protect(() => call('arb.nodeExplain', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-node-explain', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
