'use strict'

const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Place = require('../../workspaces/arborist/lib/place-dep.js')
const Native = require('../../workspaces/arborist/lib/node.js')
const Original = old('@npmcli/arborist/lib/node.js')

const strategies = ['hoisted', 'nested', 'shallow', undefined]
const describe = trial => [
  Object.keys(trial), trial.name, trial.isMine, trial.current?.location, trial.current?.version,
  trial.placed?.location, trial.placed?.version, trial.oldDep === trial.current,
  trial.top === trial, trial.canPlace?.target.location, trial.canPlace?.description,
  trial.canPlaceSelf?.canPlaceSelf?.description, trial.updateNames, trial.peerConflict,
  [...trial.checks].map(([n, c]) => [n.location, c.description, c.canPlaceSelf.description,
    c.current?.location, c.conflictChildren.map(child => [child.dep.name, child.target.location])]),
  [...trial.needEvaluation].map(n => n.location),
  trial.children.map(c => [c.name, c.parent === trial, c.top === trial.top]),
]

const simple = (mask, strategy) => (C, events) => {
  const inventory = new Map()
  inventory.query = (key, name) => { events.push(['query', key, name]); return [] }
  const target = (location, parent) => ({
    location, isTop: !parent, isProjectRoot: !parent, resolveParent: parent,
    package: { _id: mask & 1 ? 'pkg@1' : null }, edgesOut: new Map(), children: new Map(),
    root: { inventory },
    matches: () => false,
    resolve: name => { events.push(['resolve', location, name]); return null },
    * ancestry () {
      for (let n = this; n; n = n.resolveParent) {
        events.push(['ancestor', n.location])
        yield n
      }
    },
  })
  const root = target('', null)
  const middle = target('a', root)
  const from = target('a/b', middle)
  class Dep {
    constructor (options) {
      events.push(['create', Object.keys(options), options.error, options.installLinks, options.legacyPeerDeps])
      this.version = options.pkg.version
      this.edgesOut = new Map()
      this.satisfies = () => true
    }
    set parent (target) { events.push(['insert', target.location]); this.location = target.location + '/x' }
  }
  const existing = { version: '1.0.0', location: 'a/b/x' }
  const edge = {
    from, name: 'x', spec: mask & 1 ? '1.x' : '', to: mask & 2 ? existing : null, peer: false,
    error: mask & 4 ? 'INVALID' : null, valid: false,
  }
  from.edgesOut.set('x', edge)
  if (mask & 8) {
    middle.edgesOut.set('x', { peer: true })
  }
  const dep = {
    name: 'x', version: '1.1.0', package: { name: 'x', version: '1.1.0' }, constructor: Dep,
    satisfies: e => { events.push(['accept', e === edge]); return true },
    edgesOut: new Map(), errors: mask & 16 ? ['missing'] : [],
    packageExtensionsApplied: mask & 32 ? ['x'] : null, npmExtensionApplied: mask & 64 ? {} : null,
  }
  const args = {
    edge, dep, installStrategy: strategy, explicitRequest: !!(mask & 128), updateNames: mask & 256 ? ['x'] : [],
    installLinks: !!(mask & 512), legacyPeerDeps: !!(mask & 64),
    auditReport: mask & 32 ? { isVulnerable: d => { events.push(['update', d === existing]); return !!(mask & 512) } } : null,
  }
  return describe(new C(new Proxy(args, { get (obj, key) { events.push(key); return obj[key] } })))
}

const actual = (mask, installStrategy) => (C, events) => {
  const Node = C === Place ? Native : Original
  const root = new Node({ path: '/place', pkg: { name: 'project', version: '1.0.0',
    dependencies: { a: '*', ...((mask & 1) && { y: '1' }) } } })
  const from = new Node({ parent: root, pkg: { name: 'a', version: '1.0.0', dependencies: { x: '2' } } })
  if (mask & 1) {
    new Node({ parent: root, pkg: { name: 'y', version: '1.0.0' } })
  }
  if (mask & 2) {
    new Node({ parent: from, pkg: { name: 'x', version: mask & 4 ? '1.0.0' : '2.0.0' } })
  }
  const edge = from.edgesOut.get('x')
  const proposed = new Node({ sourceReference: from, path: from.path, pkg: { ...from.package } })
  const peers = mask & 8 ? { y: '2' } : undefined
  const record = ['x@2']
  const dep = new Node({ parent: proposed, pkg: { name: 'x', version: '2.0.0', peerDependencies: peers },
    packageExtensionsApplied: record })
  if (peers) {
    new Node({ parent: proposed, pkg: { name: 'y', version: '2.0.0' } })
  }
  const capture = n => [...n.inventory].map(([loc, item]) =>
    [loc, item.version, item.parent?.location, item.isLink, item.packageExtensionsApplied === record,
      [...item.edgesOut].map(([name, e]) => [name, e.type, e.to?.location, e.error, e.peerConflicted]),
      [...item.edgesIn].map(e => [e.name, e.from.location]), [...item.children.keys()]])
  events.push(capture(root), capture(proposed))
  try {
    const trial = new C({
      edge, dep, installStrategy, updateNames: [], explicitRequest: !!(mask & 16), force: !!(mask & 32),
      preferDedupe: !!(mask & 64), strictPeerDeps: !!(mask & 4), legacyPeerDeps: false,
    })
    return [describe(trial), trial.allChildren.map(describe), trial.placed === edge.to, trial.placed === dep]
  } finally {
    events.push(capture(root), capture(proposed))
  }
}

const tests = async (compare, protect) => {
  await compare(C => Object.getOwnPropertyNames(C.prototype).map(key => {
    const d = Object.getOwnPropertyDescriptor(C.prototype, key)
    const item = d.get || d.value
    return [key, item.name, item.length, d.enumerable, d.configurable]
  }))
  const outcomes = {}
  for (const strategy of strategies) {
    for (let mask = 0; mask < 1024; mask++) {
      const row = await compare(simple(mask, strategy))
      assert.equal(row.state.error, undefined)
    }
    for (let mask = 0; mask < 128; mask++) {
      const row = await compare(actual(mask, strategy))
      assert.equal(row.state.error, undefined)
      const key = row.logs.map(event => {
        assert.equal(event[1], 'placeDep')
        return event[4]
      }).join('+') || 'skip'
      outcomes[key] = (outcomes[key] || 0) + 1
    }
  }
  assert.deepEqual(outcomes, { skip: 64, OK: 176, REPLACE: 48, 'OK+OK': 152, 'REPLACE+OK': 72 })
  for (const input of [undefined, null, {}, { edge: {} }, { edge: { to: {} } }]) {
    await compare(C => new C(input))
  }
  for (const input of [[], {}, false, 1, ['place']]) {
    const { state } = await protect(() => call('arb.place', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-place', 'place-dep', Place, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
