'use strict'

const assert = require('node:assert/strict')
const EventEmitter = require('node:events')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arborist/lib/index.js')

const recorded = value => ['bigint', 'symbol'].includes(typeof value) ? [typeof value, String(value)] : value

const construct = (make, derived = false) => (base, effects) => {
  const Ctor = derived ? class Project extends base {} : base
  const opts = make()
  const trap = verb => (target, key, ...args) => {
    effects.push([verb, String(key)])
    return Reflect[verb](target, key, ...args)
  }
  const proxy = typeof opts === 'object' && opts !== null
    ? new Proxy(opts, Object.fromEntries(['get', 'has', 'set', 'ownKeys', 'getOwnPropertyDescriptor']
      .map(k => [k, trap(k)]))) : opts
  const time = (...args) => effects.push(['time', ...args])
  process.on('time', time)
  let arb
  try {
    arb = new Ctor(proxy)
  } finally {
    process.off('time', time)
    effects.push(['registry', recorded(opts?.registry)])
  }
  const live = arb.options
  assert.equal(live.Arborist, Ctor)
  assert(arb instanceof EventEmitter)
  assert.equal(arb.actualTree, opts?.actualTree)
  assert.equal(arb.virtualTree, opts?.virtualTree)
  assert.equal(arb.idealTree, opts?.idealTree === undefined ? null : opts.idealTree)
  if (opts?.packumentCache) {
    assert.equal(live.packumentCache, opts.packumentCache)
  }
  if (opts?.workspaces) {
    assert.equal(live.workspaces, opts.workspaces)
  }
  if (opts?.allowScripts) {
    assert.equal(live.allowScripts, opts.allowScripts)
  }
  assert(arb.scriptsRun instanceof Set)
  const requests = arb.explicitRequests
  requests.add('new')
  assert.equal(arb.explicitRequests.size, 0)
  const options = { ...live, Arborist: Ctor.name, packumentCache: live.packumentCache.constructor.name }
  for (const key of Object.keys(options)) {
    options[key] = recorded(options[key])
  }
  const own = Object.getOwnPropertySymbols(arb).map(s => {
    const value = arb[s]
    return [String(s), value instanceof Set || value instanceof Map ? [value.constructor.name, [...value]] : value]
  })
  return [Object.keys(arb), own, arb.path, arb.cache, arb.registry, arb.replaceRegistryHost, arb.diff,
    arb.installLinks, arb.legacyPeerDeps, options, arb.scriptsRun.size]
}

const inheritance = Api => {
  const chain = []
  for (let ctor = Api; ctor !== EventEmitter; ctor = Object.getPrototypeOf(ctor)) {
    const members = []
    assert.equal(ctor.prototype.constructor, ctor)
    assert.equal(Object.getPrototypeOf(ctor.prototype), Object.getPrototypeOf(ctor).prototype)
    for (const key of Reflect.ownKeys(ctor.prototype)) {
      const visible = typeof key === 'string' ? key : Symbol.keyFor(key)
      if (visible !== undefined) {
        const d = Object.getOwnPropertyDescriptor(ctor.prototype, key)
        members.push([typeof key, visible, d.value?.constructor.name, d.get?.name, d.set?.name])
      }
    }
    chain.push([ctor.name, ctor.length, members])
  }
  return chain
}

// The mixins are visible through Object.getPrototypeOf. A direct
// construction must initialize only the state this layer actually owns.
const layer = (depth, global) => Api => {
  let Ctor = Api
  for (let n = 0; n < depth; n++) {
    Ctor = Object.getPrototypeOf(Ctor)
  }
  const create = () => new Ctor({ global, installStrategy: 'linked', follow: true, strictPeerDeps: true })
  const a = create()
  const b = create()
  assert(a instanceof EventEmitter)
  assert.equal(Object.getPrototypeOf(a), Ctor.prototype)
  a.explicitRequests.add('x')
  assert.equal(a.explicitRequests.size, 0)
  const symbols = Object.getOwnPropertySymbols(a).map(key => {
    const value = a[key]
    if (value instanceof Set || value instanceof Map || Array.isArray(value)) {
      assert.notEqual(value, b[key])
      return [String(key), value.constructor.name, [...value]]
    }
    return [String(key), value]
  })
  return [Ctor.name, Object.keys(a), symbols]
}

const tests = async (compare, protect) => {
  const { state } = await compare(inheritance)
  assert(!state.error)
  for (const depth of [1, 2, 3, 4, 5, 6]) {
    for (const global of [false, true]) {
      const observed = await compare(layer(depth, global))
      assert(!observed.state.error)
    }
  }
  await compare(impl => {
    assert.equal(impl, impl.Arborist)
    return Object.keys(impl).map(k => [k, impl[k].name, impl[k].length])
  })
  for (let mask = 0; mask < 4096; ++mask) {
    const { state } = await compare(construct(() => ({
      actualTree: {}, virtualTree: {}, idealTree: mask & 1 ? {} : null, packumentCache: new Map(),
      installLinks: mask & 2, legacyPeerDeps: !!(mask & 4), global: mask & 8, dryRun: mask & 16,
      installStrategy: ['linked', undefined, '', 'nested'][(mask >> 5) & 3],
      lockfileVersion: [undefined, null, 1, 2, 3][mask % 5], saveType: ['prod', 'peer', 'dev', false][mask % 4],
      replaceRegistryHost: [false, 'npmjs', 'example.test', 'always'][(mask >> 7) & 3],
      workspacesEnabled: !!(mask & 512), registry: mask & 1024 ? 'https://example.test////' : '',
      allowScripts: mask & 2048 ? {} : false, path: mask & 64 ? 'child' : '.', cache: '/p/cache',
      binLinks: mask & 256 ? false : 1, packageLock: mask & 128 ? undefined : false,
      formatPackageLock: !(mask & 32), savePrefix: mask & 16 ? '' : '^', follow: mask & 4,
      force: mask & 8, strictPeerDeps: mask & 16, rebuildBundle: mask & 64, scriptShell: null,
      packageLockOnly: mask & 512, ignoreScripts: mask & 32, extra: { nested: 1 },
    }), !!(mask & 1)))
    assert.equal(state.error, undefined)
  }
  for (const key of ['lockfileVersion', 'registry', 'cache', 'saveType', 'path', 'workspaces']) {
    for (const value of [undefined, null, 0, 1, 2, 3, 4, 2.25, true, false, '', '2', 'x/', '///', '/a/b///',
      'peerOptional', 'optional', [], ['a'], {}, Symbol('value'), 2n]) {
      for (const global of [true, false]) {
        await compare(construct(() => ({ [key]: value, global })))
      }
    }
  }
  for (const create of [() => undefined, () => null, () => 1, () => ({}), () => Object.freeze({}),
    () => Object.create({ savePrefix: '~', packageLock: false, binLinks: null }),
    () => ({ get saveType () { throw new RangeError('save') } }),
    () => ({ registry: new String('file:///') }), () => ({ workspaces: ['first'], global: true })]) {
    await compare(construct(create))
  }
  for (const input of [[], {}, 0, false, ['registry'], { registry: 'x' }]) {
    const { state } = await protect(() => call('arb.constructor', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-constructor', 'index', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
