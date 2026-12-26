'use strict'

const t = require('tap')
const Edge = require('../vnpm-adapter/workspaces/arborist/lib/edge.js')
const Overrides = require('../vnpm-adapter/workspaces/arborist/lib/override-set.js')

t.test('override transitions, reload identity, cache and detach', t => {
  const actions = []
  const first = new Overrides({ overrides: { x: '2' } })
  const more = new Overrides({ overrides: { x: '3' } })
  const child = {
    name: 'x', version: '2.0.0', location: 'node_modules/x',
    updateOverridesEdgeInRemoved: old => actions.push(['old', old]),
    updateOverridesEdgeInAdded: next => actions.push(['new', next]),
    deleteEdgeIn: e => actions.push(['delete', e.to]),
    addEdgeIn: e => actions.push(['add', e.to]),
  }
  const from = {
    edgesOut: new Map(), overrides: first, location: '', isTop: true,
    root: { realpath: '/app' }, realpath: '/app', errors: [],
    packageExtensionsApplied: { selector: 'root@*', peerDependenciesMeta: ['x'] },
    npmExtensionApplied: { extensionPoint: 'transformManifest', dependencies: ['y'] },
    explain: (arg, seen) => ({ arg, seen }),
    resolve: () => child,
    addEdgeOut (e) { this.edgesOut.set(e.name, e) },
  }
  const dep = { type: 'dev', from, name: 'x', spec: '^1', accept: '' }
  const edge = new Edge(dep)
  t.equal(edge.accept, '*')
  t.equal(edge.valid, true)
  const explanation = edge.explain(['here'])
  t.equal(explanation, edge.explain())
  t.same(explanation.packageExtensions, { selector: 'root@*', field: 'peerDependenciesMeta' })
  t.equal(Object.hasOwn(explanation, 'npmExtension'), false)
  t.equal(edge.toJSON().overridden, '2')
  t.equal(edge.toJSON().from, '')
  edge.reload()
  t.not(edge.explain(), explanation)
  from.overrides = more
  edge.reload()
  t.equal(actions[1][1], first.children.get('x'))
  t.equal(actions[2][1], more.children.get('x'))
  edge.reload(true)
  t.equal(actions.length, 3)
  t.equal(edge.spec, '3')
  edge.peerConflicted = true
  t.equal(edge.toJSON().peerConflicted, true)
  const next = new Edge({ ...dep, accept: undefined })
  t.equal(edge.error, 'DETACHED')
  t.equal(edge.satisfiedBy(child), false)
  t.equal(next.invalid, true)
  child.version = '3.0.0'
  next.reload()
  t.equal(next.invalid, true)
  next.reload(true)
  t.equal(next.valid, true)
  child.overrides = first
  child.edgesOut = new Map([['z', {}]])
  next.reload(true)
  t.equal(next.invalid, true)
  t.same(from.errors, [])
  from.resolve = () => null
  next.reload()
  t.equal(next.missing, true)
  next.detach()
  next.detach()
  t.equal(next.to, null)
  t.equal(next.from, null)
  t.end()
})

t.test('scope equality, optional absence and named references', t => {
  const from = {
    edgesOut: new Map(), addEdgeOut () {}, resolve () {}, explain () {},
    package: { peerDependencies: { y: '^2' } },
    root: { package: {} },
    overrides: { getEdgeRule (edge) { return edge.overrides } },
  }
  const edge = new Edge({ name: 'x', spec: '^1', type: 'peerOptional', from })
  t.equal(edge.valid, true)
  edge.overrides = { name: 'x', value: '$y' }
  t.equal(edge.spec, '^2')
  from.sourceReference = { root: { package: { devDependencies: { y: '4' } } } }
  t.equal(edge.spec, '4')
  edge.overrides.value = '$none'
  t.throws(() => edge.spec, /Unable to resolve reference/)
  edge.overrides.value = '*'
  t.equal(edge.spec, '^1')
  t.equal(edge.satisfiedBy({ name: 'y' }), false)
  t.end()
})

t.test('an override re-reads the winner, preserves identity and uses the local fallback', t => {
  const result = { version: 'from local' }
  let reads = 0
  const from = {
    edgesOut: new Map(), addEdgeOut () {}, resolve () {},
    root: {
      package: {
        devDependencies: { get y () { return ++reads === 1 ? 'probe' : '' } },
        get dependencies () { throw new Error('already selected a field') },
      },
    },
    package: { peerDependencies: { y: result } },
  }
  const edge = new Edge({ type: 'prod', name: 'x', spec: '1', from })
  edge.overrides = { name: 'x', value: '$y' }
  t.equal(edge.spec, result)
  t.equal(reads, 2)
  t.throws(() => edge.spec, /already selected a field/)
  reads = 0
  edge.overrides = {
    name: 'x',
    get value () {
      return ++reads === 5 ? { [Symbol.toPrimitive] (hint) { return hint } } : '$missing'
    },
  }
  from.root.package = {}
  t.throws(() => edge.spec, /Unable to resolve reference string/)
  t.equal(reads, 5)
  t.end()
})
