'use strict'

// workspaces/arborist/test/edge.js. Record the lifetime of real Edge
// instances and observe object identity before serializing a snapshot.
const assert = require('node:assert/strict')
const { inspect } = require('node:util')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/edge.js')
const types = ['prod', 'dev', 'optional', 'peer', 'peerOptional', 'workspace']
const fields = ['devDependencies', 'optionalDependencies', 'dependencies', 'peerDependencies']

const source = (log, target, scope) => ({
  errors: [], root: { package: {}, realpath: '/app' }, realpath: '/app/sub',
  location: 'sub', package: {}, edgesOut: new Map(),
  resolve (name) { log.push(['resolve', name]); return target() },
  addEdgeOut (edge) {
    log.push(['from', edge.from === this, edge.name, edge.peerConflicted])
    this.edgesOut.set(edge.name, edge)
  },
  explain (arg, seen) { log.push(['explain', arg, seen]); return { name: 'from' } },
  overrides: scope && { getEdgeRule (edge) { log.push(['rule', edge.rawSpec]); return scope() } },
})
const rule = (keySpec, value, name = 'x') => ({
  name, keySpec, value,
  isEqual (other) { return this === other },
})
const child = (log, id, version) => ({
  name: 'x', location: 'node_modules/x', version, edgesOut: new Map(), edgesIn: new Set(),
  addEdgeIn (edge) {
    log.push([id, 'add', edge.to === this, edge.error])
    this.edgesIn.add(edge)
  },
  deleteEdgeIn (edge) {
    log.push([id, 'remove', edge.to === this, edge.error])
    this.edgesIn.delete(edge)
  },
  updateOverridesEdgeInAdded (entry) { log.push([id, 'after', entry?.value]) },
  updateOverridesEdgeInRemoved (entry) { log.push([id, 'before', entry?.value]) },
})
const observe = (e, from, to) => {
  const explanation = e.explain(['first'])
  return [e.name, e.type, e.spec, e.rawSpec, e.accept, e.optional, e.peer, e.workspace, e.dev, e.prod,
    e.valid, e.error, e.missing, e.invalid, e.peerLocal, e.bundled, e.peerConflicted,
    Object.keys(e), e.from === from, e.to === to, to?.edgesIn.has(e),
    e.toJSON(), e[inspect.custom](), explanation, e.explain(['cached']) === explanation]
}

const drive = (type, mask) => (Edge, log) => {
  const left = child(log, 1, '1.2.0')
  const right = child(log, 2, '2.0.0')
  let node = mask & 1 ? left : null
  let scope = mask & 2 ? rule('1.2.0', '2') : null
  const from = source(log, () => node, () => scope)
  from.isTop = !!(mask & 4)
  if (mask & 8) {
    left.parent = from
    right.parent = from
  }
  if (mask & 16) {
    from.package.bundleDependencies = ['x']
    left.inDepBundle = true
  }
  const spec = type === 'workspace' ? 'file:../x' : '^1'
  const edge = new Edge({ name: 'x', type, spec, from, accept: mask & 32 ? '2' : undefined })
  const stages = [observe(edge, from, node)]
  const before = edge.explain()
  scope = rule('*', '3')
  edge.reload()
  stages.push(edge.explain() !== before, edge.error, edge.spec)
  edge.reload(true)
  stages.push(edge.error)
  node = right
  edge.reload()
  stages.push(observe(edge, from, node))
  from.overrides = undefined
  edge.reload()
  stages.push(Object.hasOwn(edge, 'overrides'))
  const newer = new Edge({ name: 'x', type, from, spec })
  assert.equal(from.edgesOut.get('x'), newer)
  assert.deepEqual([...right.edgesIn], [newer])
  stages.push(observe(edge, null, null), edge.satisfiedBy(left))
  newer.detach()
  newer.detach()
  assert.equal(from.edgesOut.size, 0)
  assert.equal(left.edgesIn.size + right.edgesIn.size, 0)
  return [stages, from.errors.map(e => [e.name, e.message, e])]
}

const selective = (value, key, raw, version, flags) => (Edge, log) => {
  const scope = rule(key, value)
  const from = source(log, () => undefined, () => scope)
  const edge = new Edge({ type: 'prod', from, name: 'x', spec: raw, accept: flags & 1 ? '3' : undefined })
  const candidate = {
    get name () { log.push('name'); return flags & 4 ? 'y' : 'x' },
    get version () { log.push('version'); return version },
    get inDepBundle () { log.push('bundle'); return !!(flags & 2) },
  }
  const result = edge.satisfiedBy(candidate)
  if (flags & 4) {
    assert.equal(result, false)
    assert.equal(log.at(-1), 'name')
  }
  return [result, from.errors.map(e => [e.name, e.message, e])]
}

const lookup = (root, local, virtual, fail) => (Edge, log) => {
  const from = source(log, () => undefined, () => rule('*', '$source'))
  let reads = 0
  const pkg = (which, mask) => Object.fromEntries(fields.map((key, i) => {
    const map = {
      get source () {
        log.push([which, key])
        if (++reads === fail) {
          throw new Error('interrupt ' + reads)
        }
        return mask & (1 << i) ? which + i : ''
      },
    }
    return [key, map]
  }))
  from.package = pkg('local', local)
  from.root.package = pkg('root', root)
  if (virtual) {
    from.sourceReference = { root: { package: pkg('source', root) } }
  }
  return new Edge({ type: 'peer', from, name: 'x', spec: '1' }).spec
}

const tests = async (compare, protect) => {
  await compare(E => [E.length, E.name, Object.getOwnPropertyNames(E), E.types, E.errors,
    Object.isFrozen(E.types), Object.isFrozen(E.errors), Object.getOwnPropertyNames(E.prototype),
    Object.getOwnPropertySymbols(E.prototype).map(String)])
  for (const type of [...types, 'bad', null, undefined, 123, {}]) {
    for (const name of ['x', 1, null]) {
      for (const spec of ['1', 'file:../local', null, 4, 'bad tag']) {
        for (const accept of [undefined, '', true]) {
          for (const present of [true, false]) {
            await compare((E, log) => {
              const from = present ? source(log, () => undefined) : null
              const edge = new E({ name, from, spec, type, accept })
              return [Object.keys(edge), edge.accept, edge.error]
            })
          }
        }
      }
    }
  }
  for (const type of types) {
    for (let i = 0; i < 64; i++) {
      await compare(drive(type, i))
    }
  }
  for (const value of ['2', '3', '*', 'bad tag', 'npm:z@2']) {
    for (const key of ['1.2.0', '1', '*', 'bad tag']) {
      for (const raw of ['^1', '2', '1 || 3', 'bad tag']) {
        for (const version of ['1.2.0', '1.4.0', '2.0.0', '3.1.0', '4.0.0']) {
          for (let i = 0; i < 8; i++) {
            await compare(selective(value, key, raw, version, i))
          }
        }
      }
    }
  }
  for (let a = 0; a < 16; a++) {
    for (let b = 0; b < 16; b++) {
      for (const virtual of [false, true]) {
        await compare(lookup(a, b, virtual))
      }
    }
  }
  for (let fail = 1; fail <= 9; fail++) {
    const { state } = await compare(lookup(0, 8, true, fail))
    assert.equal(state.error.message, 'interrupt ' + fail)
  }
  for (const args of [1, 'edge', [], {}, false]) {
    const { state } = await protect(() => call('arb.edge', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-edge', 'edge', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
