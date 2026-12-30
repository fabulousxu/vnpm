'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { createHash } = require('node:crypto')
const { join, resolve } = require('node:path')
const fs = require('node:fs')
const { runCases, shape } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const tag = 'exec'
const old = createRequire(resolve(process.argv[2], 'node_modules/libnpmexec/lib/index.js'))
const npa = old('npm-package-arg')
const cache = resolve('cache')
const project = resolve('project')
const ci = { isCI: false }
let current
let events
const injected = (id, exports) => {
  require.cache[id] = { id, loaded: true, exports }
}
const read = async opts => {
  events.push(['question', opts])
  if (current.answer === 'FAIL') {
    throw Object.assign(new Error('no input'), { code: 'ETEST' })
  }
  return current.answer
}
const noTTY = () => {
  events.push(['noTTY'])
  return !current.tty
}
const foos = (name, version, bin, src) => ({
  name, version, _id: name + '@' + version, _from: src,
  _resolved: src || 'https://example.test/' + name, bin: { [bin]: 'b.js' },
})
const manifest = async spec => {
  if (typeof spec === 'string') {
    return {}
  }
  const value = npa(spec.raw, project)
  const name = value.name || 'tool'
  const from = value.registry ? undefined : value.saveSpec
  events.push(['manifest', spec.raw])
  const pkg = { ...foos(name, '1.2.3', 'advertised', from), ...current.metadata }
  if (current.field) {
    const key = current.field
    Object.defineProperty(pkg, key, { get () {
      events.push(['get', key])
      throw Object.assign(new Error('read ' + key), { code: 'EFIELD' })
    } })
  }
  return pkg
}
const tree = nodes => ({ inventory: { query: (k, name) => {
  assert.equal(k, 'packageName')
  events.push(['query', name])
  return new Set(nodes.filter(n => n.packageName === name))
} } })
const runScript = state => {
  events.push(['run', shape(state)])
  return state.args
}
const installed = name => {
  const pkg = foos(name, '1.2.3', 'on-disk')
  pkg.resolved = pkg._resolved
  return { pkgid: pkg._id, packageName: name, package: pkg, depth: 0, realpath: '/installed' }
}
class Arborist {
  constructor (opts) {
    this.options = opts
    this.path = opts.path
    this.local = opts.path === project
    events.push(['constructor', shape(opts)])
  }
  async loadActual () {
    events.push(['load', this.path])
    if (this.local) {
      return tree([])
    }
    assert(fs.statSync(join(this.path, 'concurrency.lock')).isDirectory())
    const file = join(this.path, 'package.json')
    current.file = file
    if (current.doc !== null) {
      fs.writeFileSync(file, current.doc || '{}\n', { mode: 0o640 })
      current.stamp = fs.statSync(file, { bigint: true })
    }
    return tree(current.nodes || [])
  }
  async buildIdealTree (opts) {
    events.push(['ideal', shape(opts)])
    const pkg = { name: 'p', version: '1.2.3' }
    if (current.installScript) {
      pkg.scripts = { install: 'fixture' }
    }
    this.idealTree = { inventory: new Map([['p', { package: pkg, name: 'p' }]]) }
  }
  async reify (opts) {
    events.push(['reify', shape(opts)])
    assert(fs.statSync(join(this.path, 'concurrency.lock')).isDirectory())
    assert.equal(this.options.dryRun, false)
    assert.equal(this.options.packageLockOnly, false)
    assert.equal(opts.save, true)
    if (current.failure) {
      throw Object.assign(new Error('reify error'), { code: 'EFIXTURE' })
    }
  }
}
for (const [name, api] of Object.entries({
  './run-script.js': runScript, 'ci-info': ci, './no-tty.js': noTTY, '@npmcli/arborist': Arborist,
  pacote: { manifest }, read: { read },
})) {
  injected(old.resolve(name), api)
}
injected(require.resolve('../../workspaces/libnpmexec/lib/no-tty.js'), noTTY)
injected(require.resolve('../../workspaces/exec-ci.cjs'), ci)
injected(require.resolve('../../workspaces/exec-reader.cjs'), { read })
const prepare = require('../../workspaces/exec-cache.cjs')
const install = require('../../workspaces/exec-install.cjs')(Arborist)
const api = require('../../workspaces/exec-discover.cjs')({ Arborist, manifest, runScript, install })
const key = packages => {
  const text = packages.map(value => {
    const spec = npa(value)
    return spec.type === 'directory' ? spec.fetchSpec : value
  }).sort((a, b) => a.localeCompare(b, 'en')).join('\n')
  return createHash('sha512').update(text).digest('hex').slice(0, 16)
}
const status = r => r.state.error?.properties[1].find(([k]) => k === 'code')?.[3][1]
const exercise = fixture => async (fn, base, effects) => {
  if (fn !== api) {
    delete require.cache[old.resolve('./index.js')]
    fn = old('./index.js')
  }
  fs.rmSync(cache, { recursive: true, force: true })
  current = { ...fixture }
  ci.isCI = !!fixture.ci
  events = effects
  const values = fixture.packages || []
  const opts = { args: ['p', 'arg'], packages: [...values], yes: fixture.yes, path: project,
    runPath: project, localBin: join(project, 'node_modules/.bin'), npxCache: cache, save: false,
    packageLockOnly: true, dryRun: true, ...fixture.opts }
  const input = (kind, accept, reject, ask) => {
    assert.equal(kind, 'read')
    effects.push(['read'])
    ask().then(accept, reject)
  }
  process.on('input', input)
  try {
    return await fn(opts)
  } finally {
    process.off('input', input)
    effects.push(['argv', opts.args])
    if (current.file) {
      const dir = resolve(cache, key(values.length ? values : ['p']))
      assert.equal(current.file, join(dir, 'package.json'))
      assert(!fs.existsSync(join(dir, 'concurrency.lock')))
      assert.deepEqual(fs.readdirSync(cache), [dir.split('/').at(-1)])
      if (current.stamp) {
        const after = fs.statSync(current.file, { bigint: true })
        assert.equal(after.ino, current.stamp.ino)
        events.push(['file', fs.readFileSync(current.file, 'utf8'), String(after.mode),
          after.ctimeNs === current.stamp.ctimeNs])
      }
    }
  }
}
const tests = async (compare, protect, origin, contrast) => {
  const check = async fixture => {
    const r = await compare(tag, exercise(fixture))
    assert.notEqual(r.state.error?.name, 'AssertionError')
    return r
  }
  for (const packages of [[], ['p@1.2.3'], ['p@next'], ['p@*', 'q', '@s/a@^1'],
    ['z@^1', 'a@latest', 'Z@1'], ['q', 'p'], ['p', 'p'], ['./dep'], ['file:../dep'],
    ['https://example.test/file.tgz']]) {
    for (const doc of ['{}', '{}\n', '{"a":1}', '{\r\n\t"v": 2\r\n}\r\n',
      '{\n    "x": true,\n    "_npx": {},\n    "_id": "custom"\n}\n',
      JSON.stringify({ _npx: { packages: packages.length ? packages : ['p'] } })]) {
      const r = await check({ packages, doc, yes: true })
      assert.equal(r.state.error, undefined)
      assert.equal(r.effects.filter(e => e[0] === 'reify').length, 1)
      assert.equal(r.effects.filter(e => e[0] === 'run').length, 1)
    }
  }
  for (const packages of [[], ['p@1.2.3'], ['p', 'q']]) {
    for (const tty of [false, true]) {
      for (const ci of [false, true]) {
        for (const yes of [undefined, false, true]) {
          const answers = tty && !ci && yes === undefined ? [' Y', 'yes', 'y', 'n', '', 'no', 'FAIL'] : ['n']
          for (const answer of answers) {
            const r = await check({ packages, tty, ci, yes, answer })
            const asked = tty && !ci && yes === undefined
            const allowed = yes !== false && (!asked || /^y/i.test(answer.trim()))
            assert.equal(r.effects.some(e => e[0] === 'read'), asked)
            assert.equal(r.effects.some(e => e[0] === 'run'), allowed)
            assert.equal(r.effects.some(e => e[0] === 'reify'), allowed)
            assert.equal(r.logs.length, Number(yes === undefined && !asked))
          }
        }
      }
    }
  }
  for (const installScript of [false, true]) {
    for (const ignoreScripts of [true, false]) {
      const opts = { strictAllowScripts: true, ignoreScripts }
      const r = await check({ yes: true, opts, installScript })
      if (installScript && !ignoreScripts) {
        assert.equal(status(r), 'ESTRICTALLOWSCRIPTS')
        assert(!r.effects.some(e => ['run', 'reify'].includes(e[0])))
      } else {
        assert.equal(r.state.error, undefined)
      }
    }
  }
  for (const packages of [[], ['p@*'], ['p@1.2.3'], ['p@latest']]) {
    const r = await check({ packages, nodes: [installed('p')], yes: false })
    assert.deepEqual(r.state.result, shape([packages.length ? 'p' : 'on-disk', 'arg']))
    assert(!r.effects.some(e => ['reify', 'read'].includes(e[0])))
  }
  for (const doc of [null, 'not json', '{']) {
    const r = await check({ doc, yes: true })
    assert.equal(status(r), doc === null ? 'ENOENT' : 'EJSONPARSE')
  }
  assert.equal(status(await check({ failure: true, yes: true })), 'EFIXTURE')

  // Throwing accessors must only be observed on the chosen source branch.
  for (const spec of ['p', 'p@1.2.3', 'p@next', '@s/tool@^1', './dep',
    'file:../dep', 'https://example.test/file.tgz']) {
    const registry = npa(spec, project).registry
    const selected = registry ? '_id' : '_from'
    for (const field of registry ? ['_id', '_from'] : ['_id', '_from', 'version']) {
      const r = await check({ packages: [spec], yes: true, field })
      const invoked = r.effects.filter(e => e[0] === 'get')
      const failed = field === selected
      assert.deepEqual(invoked, failed ? [['get', field]] : [])
      assert.equal(status(r), failed ? 'EFIELD' : undefined)
      assert.equal(r.effects.some(e => e[0] === 'reify'), !failed)
      assert.equal(r.effects.some(e => e[0] === 'run'), !failed)
    }
  }

  for (const yes of ['false', 1, {}]) {
    const pair = await contrast(tag, exercise({ yes }), [])
    assert(pair.original.effects.some(e => e[0] === 'run'))
    assert(!pair.native.effects.some(e => e[0] === 'reify'))
    assert.match(pair.native.state.error.message, /npx canceled/)
  }
  for (const metadata of [{ name: 'q' }, { _id: 'q@1' }, { version: 'bad', _id: 'p@bad' }]) {
    const pair = await contrast(tag, exercise({ yes: true, metadata }), [])
    assert(pair.original.effects.some(e => e[0] === 'reify'))
    assert(!pair.native.effects.some(e => e[0] === 'reify'))
    assert.equal(status(pair.native), 'EINVALIDTREE')
  }

  const guarded = async (test, code) => {
    fs.rmSync(cache, { recursive: true, force: true })
    fs.mkdirSync(cache)
    const r = await protect(tag, () => test(join(cache, key(['p']))))
    assert.equal(status(r), code)
  }
  for (const name of ['', 'node_modules', 'package.json', 'package-lock.json']) {
    await guarded(dir => {
      if (name) {
        fs.mkdirSync(dir)
      }
      fs.symlinkSync(project, join(dir, name))
      return prepare(cache, ['p'])
    }, 'EUNSAFECACHE')
  }
  await guarded(async dir => {
    const target = await prepare(cache, ['p'])
    fs.renameSync(dir, dir + '.old')
    fs.mkdirSync(dir)
    return target.save()
  }, 'ESTALE')
  await guarded(async dir => {
    const target = await prepare(cache, ['p'])
    const file = join(dir, 'package.json')
    fs.writeFileSync(file, '{}')
    fs.linkSync(file, file + '.other')
    return target.save()
  }, 'EUNSAFECACHE')
  const ids = [cache, ['p'], ['p']]
  for (const [op, data] of [['prepare', [cache, ['p'], ['q']]], ['prepare', [cache, ['a\nb'], ['a\nb']]],
    ['prepare', [cache, [], []]], ['prepare', ['/', ['p'], ['p']]], ['prepare', [cache, [2], [2]]],
    ['confirm', [['p'], 2, false, true]], ['confirm', [[], null, false]], ['add', []], ['reply', null],
    ['record', [ids, null]], ['record', [null, '']], ['record', [ids, 'null']]]) {
    await guarded(() => call('exec.' + op, data), op === 'record' && data[1] === 'null' ? 'EINVALIDTREE' : 'EAPIPROTOCOL')
  }
}
runCases('exec-cache.jsonl', { [tag]: api }, tests)
