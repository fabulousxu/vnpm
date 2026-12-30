'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve, join } = require('node:path')
const { mkdirSync, writeFileSync } = require('node:fs')
const { runCases, shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const create = require('../../workspaces/exec-discover.cjs')
const old = createRequire(resolve(process.argv[2], 'node_modules/libnpmexec/lib/index.js'))
const replace = (name, exports) => {
  const id = old.resolve(name)
  require.cache[id] = { id, loaded: true, exports }
}

let events
let sample
const failure = code => Object.assign(new Error('failure-' + code), { code })
const name = n => n.package.name
const candidate = (name, version, bin, extra = {}) => ({
  name, version, _id: name + '@' + version, _resolved: 'https://example.test/' + name + '/' + version,
  bin: { [bin]: 'tool' }, ...extra,
})
const installed = (name, version, bin, top = true, extra = {}) => ({
  package: candidate(name, version, bin, extra), depth: top ? 0 : 1, realpath: resolve('dep', name),
  pkgid: name + '@' + version, packageName: name,
})
const fakeTree = nodes => ({ inventory: { query: (key, value) => {
  assert.equal(key, 'packageName')
  events.push(['query', key, value])
  return Array.isArray(nodes) ? new Set(nodes.filter(n => name(n) === value)) : nodes
} } })

class Arborist {
  constructor (opts) {
    events.push(['ctor', shape(opts)])
    this.global = !!opts.global
  }
  async loadActual () {
    events.push(['load', this.global])
    const value = this.global ? sample.remote : sample.nodes
    if (typeof value === 'string') {
      throw failure(value)
    }
    return fakeTree(value || [])
  }
}
const runScript = state => {
  events.push(['run', shape(state), state.args === sample.args])
  if (sample.error) {
    throw failure(sample.error)
  }
  return { done: true }
}
const manifest = async (spec, opts) => {
  if (typeof spec === 'string') {
    events.push(['check', spec, shape(opts)])
    const pkg = sample.projects?.[spec]
    if (!pkg || typeof pkg === 'string') {
      throw failure(pkg || 'ENOENT')
    }
    return pkg
  }
  const { Arborist: ctor, ...rest } = opts
  events.push(['manifest', spec.raw, spec.type, spec.name ?? null, spec.rawSpec,
    !!spec.registry, shape(rest), ctor === Arborist])
  if (sample.fetchError) {
    throw failure(sample.fetchError)
  }
  return sample.response || candidate(spec.name || 'file', '2.0.0', 'translated')
}
replace('@npmcli/arborist', Arborist)
replace('pacote', { manifest })
replace('./run-script.js', runScript)
const api = create({ Arborist, manifest, runScript, install: () => assert.fail('unexpected installation') })
const tag = 'exec'

const trial = fixture => async (fn, base, effects) => {
  events = effects
  sample = fixture
  const opts = structuredClone(fixture.opts)
  sample.args = opts.args
  const pending = fn(opts)
  effects.push(['immediate', shape(opts)])
  try {
    return await pending
  } finally {
    effects.push(['after', shape(opts)])
  }
}
const failed = r => r.state.error?.message
const succeeded = r => assert.deepStrictEqual(r.state.result, shape({ done: true }))
const reset = fn => {
  // Each reference comparison starts in a fresh module scope. The cross-
  // call cases below deliberately retain a single module instance.
  if (fn === api) {
    return fn
  }
  delete require.cache[old.resolve('./index.js')]
  return old('./index.js')
}

const tests = async (compare, protect, origin, contrast) => {
  const check = async (opts, flags = {}) => {
    const rx = await compare(tag, (fn, base, effects) => trial({ opts, ...flags })(reset(fn), base, effects))
    assert.notEqual(rx.state.error?.name, 'AssertionError')
    return rx
  }
  const bin = resolve('project/node_modules/.bin')
  const localBin = resolve('project/a/b/node_modules/.bin')
  const globalBin = resolve('global/bin')
  const globalPath = resolve('global/lib')
  for (const dir of [bin, localBin, globalBin]) {
    mkdirSync(dir, { recursive: true })
  }
  for (const [dir, files] of [[bin, ['local', 'shared']], [localBin, ['shared']],
    [globalBin, ['global', 'shared', 'translated']]]) {
    for (const file of files) {
      writeFileSync(join(dir, file), 'no execution')
    }
  }
  const project = { path: resolve('project'), runPath: resolve('project/a'), localBin, globalPath, globalBin }
  for (const options of [{}, { args: [] }, { args: [], pkgPath: ['a'] }, { call: 'true' },
    { call: 'run', args: ['local'] }, { args: ['global'] }, { args: ['shared'] }, { args: ['local', 'x'] }]) {
    succeeded(await check({ ...project, ...options }))
  }
  for (const path of [project.path, '.', 'sub']) {
    for (const pkgPath of [undefined, '.', 'sub', ['sub', '.'], [], [path]]) {
      for (const cmd of ['local', 'global', 'shared', 'unknown']) {
        const opts = { ...project, pkgPath, path, args: [cmd, 'a'], yes: false, allowDirectory: 'none' }
        const projects = { sub: { bin: { [cmd]: 'ok' } }, '.': 'EJSONPARSE' }
        await check(opts, { projects })
        await check(opts, { projects, error: 'ESCRIPT' })
      }
    }
  }
  // Real inventory queries are ordered iterables. The first acceptable
  // node closes the iterator. Unused getters must stay untouched.
  const watch = (n, field, stop) => {
    const obj = field === 'version' || field === 'resolved' ? n.package : n
    const value = obj[field]
    Object.defineProperty(obj, field, { get () {
      events.push(['read', field])
      if (field === stop) {
        throw failure('EREAD')
      }
      return value
    } })
  }
  const live = (stop, index, top) => {
    const node = installed('p', index ? '2.0.0' : '1.0.0', 'translated', top,
      { resolved: index ? 'https://example.test/p/2.0.0' : 'https://example.test/p/1.0.0' })
    for (const field of ['depth', 'isTop', 'pkgid', 'version', 'resolved', 'realpath', 'packageName']) {
      watch(node, field, stop)
    }
    return node
  }
  for (const raw of ['p', 'p@*', 'p@1.0.0', 'p@2.0.0', 'p@^1', 'p@^2', 'p@latest', 'p@next']) {
    for (const global of [false, true]) {
      for (const stop of [null, 'depth', 'pkgid', 'version', 'resolved', 'realpath', 'after']) {
        const rows = { * [Symbol.iterator] () {
          try {
            events.push(['next', 0])
            yield live(stop, 0, !global)
            events.push(['next', 1])
            yield live(stop, 1, true)
            events.push(['next', 2])
            if (stop === 'after') {
              throw failure('EEXHAUST')
            }
          } finally {
            events.push(['close'])
          }
        } }
        await check({ ...project, args: [raw] }, global ? { remote: rows } : { nodes: rows })
      }
    }
  }
  const base = installed('p', '1.0.0', 'first')
  const second = installed('p', '2.0.0', 'second')
  const nested = installed('p', '1.2.0', 'deep', false)
  const remote = [installed('p', '2.0.0', 'server', true, { resolved: 'https://example.test/p/2.0.0' })]
  const available = [
    { nodes: [base] }, { nodes: [nested, base, second] }, { nodes: [second, nested, base] },
    { nodes: [], remote }, { nodes: [base], remote: [nested] }, { nodes: remote },
    { nodes: [], remote: 'EACCES' }, { nodes: 'EIO' }, { nodes: [], fetchError: 'ENOTFOUND' },
    { nodes: [], response: candidate('p', '2.0.0', 'changed', { bin: {} }) },
    { nodes: [installed('p', '1.1.0', 'local', true, { bin: { p: 'a', another: 'b' } })] },
  ]
  for (const raw of ['p', 'p@*', 'p@1.0.0', 'p@1.2.0', 'p@^1', 'p@2', 'p@latest', 'p@next',
    '@s/p', 'alias@npm:p', 'file:./dep', 'file:../x.tgz', 'https://example.test/archive.tgz']) {
    for (const flags of available) {
      const x = await check({ ...project, args: [raw, '--', 'ok'] }, flags)
      if (raw === 'p' && flags.nodes[0] === nested) {
        succeeded(x)
        assert.equal(x.effects.at(-2)[1][1][0][3][1][0][3][1], 'deep')
      }
      await check({ ...project, packages: [raw], args: ['go'] }, flags)
    }
  }
  for (const packages of [['p', 'q'], ['p', 'p@*'], ['p@1', 'q@2.0.0'], ['p', 'file:./x']]) {
    for (const flags of [{}, { nodes: [base, installed('q', '2.0.0', 'q')] }]) {
      const result = await check({ ...project, packages, call: 'run' }, flags)
      if (flags.nodes && !packages.at(-1).startsWith('file:')) {
        succeeded(result)
      }
    }
  }

  const changed = await contrast(tag, async (fn, base, effects) => {
    const scoped = reset(fn)
    for (const [domain, bin] of [['one', 'alpha'], ['two', 'beta']]) {
      const opts = { ...project, args: ['p@latest'], registry: 'https://' + domain + '.test/' }
      const x = await trial({ opts, response: candidate('p', '1', bin) })(scoped, base, effects)
        .catch(err => err)
      assert.equal(x.message, 'Must provide a valid npxCache path')
    }
    return effects.filter(e => e[0] === 'manifest').length
  }, [])
  assert.equal(changed.original.state.result[1], 1)
  assert.equal(changed.native.state.result[1], 2)
  for (const [r, label] of [[changed.original, 'alpha'], [changed.native, 'beta']]) {
    const after = r.effects.at(-1)[1]
    const args = after[1].find(([k]) => k === 'args')[3]
    assert.equal(args[1][0][3][1], label)
  }
  for (const cmd of ['constructor', 'toString', '__proto__']) {
    writeFileSync(join(localBin, cmd), 'no execution')
    const fixture = { opts: { ...project, args: [cmd] }, projects: { '.': { bin: {} } } }
    const pair = await contrast(tag, (fn, base, effects) => trial(fixture)(reset(fn), base, effects), [])
    assert.equal(failed(pair.original), 'Must provide a valid npxCache path')
    succeeded(pair.native)
    assert(!pair.native.effects.some(e => e[0] === 'manifest'))
  }
  for (const value of [undefined, '']) {
    const fixture = { opts: { ...project, args: ['p@latest'] },
      nodes: [installed('p', '1', 'installed', true, { resolved: value })],
      response: candidate('p', '2', 'new', { _resolved: value }) }
    const pair = await contrast(tag, (fn, base, effects) => trial(fixture)(reset(fn), base, effects), [])
    succeeded(pair.original)
    assert.equal(failed(pair.native), 'Must provide a valid npxCache path')
    assert(!pair.native.effects.some(e => e[0] === 'run'))
  }
  for (const code of ['EAPIPROCESS', 'EAPISIZE', 'EAPIPROTOCOL']) {
    for (const target of ['project', 'global']) {
      const opts = { ...project, args: [target === 'project' ? 'local' : 'p'] }
      const flags = target === 'project' ? { projects: { '.': code } } : { remote: code }
      const r = await protect(tag, trial({ opts, ...flags }))
      assert.equal(failed(r), 'failure-' + code)
    }
  }
  for (const [op, input] of [['initial', []], ['initial', ['', [], [3]]],
    ['lookup', ['/', '/', [], [], {}, null]], ['lookup', []]]) {
    const r = await protect(tag, () => call('exec.' + op, input))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('exec-discover.jsonl', { [tag]: api }, tests)
