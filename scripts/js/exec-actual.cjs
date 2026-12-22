'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const fs = require('node:fs')
const { join, resolve } = require('node:path')
const { networkInterfaces } = require('node:os')
const old = createRequire(resolve(process.argv[2], 'workspaces/libnpmexec/package.json'))
const npa = old('npm-package-arg')
const Arborist = old('@npmcli/arborist')
const { load, prepare } = require('../../workspaces/exec-actual.cjs')
const { request, missing } = require('../../workspaces/exec-match.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { shape } = require('./api-live.cjs')
assert.deepEqual(Object.keys(networkInterfaces()), ['lo'])
const fd = fs.openSync('exec-actual.jsonl', 'wx', 0o600)
const counts = { direct: 0, protection: 0, entries: 0, failed: 0 }
const save = (original, tag, result) => fs.writeSync(fd, JSON.stringify({ original, tag, result }) + '\n')
const pair = (tag, a, b) => {
  save(true, tag, a)
  save(false, tag, b)
  assert.deepStrictEqual(b, a, tag + ' ' + JSON.stringify({ a, b }))
  counts.direct++
  if (a.error) {
    counts.failed++
  }
}
const guard = (tag, result) => {
  save(false, tag, result)
  counts.protection++
}
const observe = async fn => {
  const events = []
  const collect = (...args) => events.push(shape(args))
  process.on('log', collect)
  try {
    return { result: await fn(), events }
  } catch (error) {
    return { error: [error.name, error.message, shape(error)], events }
  } finally {
    process.off('log', collect)
  }
}
const read = async (native, path, flags) => {
  const opts = { path, ...flags }
  const tree = native ? await load(prepare(opts), opts) : await new Arborist(opts).loadActual()
  const nodes = []
  for (const [key, n] of tree.inventory) {
    const fields = ['name', 'version', 'bin', '_id', 'resolved', '_resolved', '_from']
    const pkg = Object.fromEntries(fields.filter(k => Object.hasOwn(n.package, k)).map(k => [k, n.package[k]]))
    nodes.push([key, n.location, n.name, n.path, n.realpath, n.pkgid, n.isTop, n.packageName, shape(pkg)])
  }
  const byName = [...new Set([...tree.inventory.values()].map(n => n.packageName))].sort().map(name =>
    [name, Array.from(tree.inventory.query('packageName', name), n => n.location)])
  return { nodes: nodes.sort(([a], [b]) => a.localeCompare(b, 'en')), byName, registry: opts.registry }
}

const describe = (native, raw, where) => {
  const spec = native ? request(raw, where) : npa(raw, where)
  const canonical = spec.type === 'directory' ? spec.fetchSpec : spec.raw
  const lookup = !!spec.registry && spec.type !== 'tag'
  return [spec.raw, spec.name ?? null, spec.rawSpec, spec.type,
    native ? spec.canonical : canonical, !!spec.registry,
    native ? spec.local : lookup, native ? spec.cached : lookup && spec.name !== spec.raw]
}

const main = async () => {
  const pkg = (name, version = '1.0.0', rest = {}) => ({
    name, version, bin: { [name.split('/').at(-1)]: './bin.js' }, ...rest,
  })
  const base = resolve('project')
  const inputs = ['p', 'p@', 'p@*', 'p@1.2.3', 'p@^1.2.3', 'p@latest', 'p@1 - 2', 'p@beta',
    'alias@npm:p@^1.0.0', 'p@npm:@s/pkg@1.0.0', '@s/p', '@s/p@next', '@s/p@v1.0.0',
    '@s/p@*', '1', '*', '', '.', '..', './p', 'file:../p', 'file:p', 'file:p@1.0.0', 'file:/p',
    './a.tgz', 'a.tar.gz', 'p@file:./p', 'p@file:../sub', '~/work', '/tmp/a b', 'u/repo',
    'git+https://example.test/p#branch', 'https://example.test/a.tgz', 'github:u/p#main',
    'p@https://example.test/p', 'bad name@1', '@', 'foo@bad tag', 'x@npm:alias@npm:test',
    'x@npm:./p', 'xxx+no://bad']
  for (const where of [process.cwd(), base, resolve(base, 'other')]) {
    for (const v of inputs) {
      await pair('spec ' + v, await observe(() => describe(false, v, where)),
        await observe(() => describe(true, v, where)))
    }
  }

  const a = pkg('a', '1.0.0', { resolved: 'https://example.test/a' })
  const top = pkg('root', '2.0.0', { dependencies: { a: '*' } })
  const fixtures = [{}, { '': top }, { '': top, a }, { '': {}, a },
    { '': top, alias: a }, { '': top, '@scope/tool': pkg('@scope/tool') },
    { '': top, a, 'a/node_modules/p': pkg('p'), p: pkg('p', '2.0.0') },
    { '': top, a, 'a/node_modules/q': pkg('q', '1.0.0', { bin: './entry' }) },
    { '': top, a: pkg('a', 'pre', { bin: ['b/one', 'b/two'] }) },
    { '': { name: 'root', bin: 'bin.js' }, a: { version: '1.2.3' } },
    { '': { name: 'alias-root', dependencies: { alias: 'npm:a@*' } }, alias: a },
    { '': top, a: '{bad' }, { '': top, a: 'link' }, { '': top, a: { name: 'a' } }]
  for (const [index, fixturesForCase] of fixtures.entries()) {
    const path = join(base, 'trial' + index)
    fs.mkdirSync(path)
    for (const [name, data] of Object.entries(fixturesForCase)) {
      let dir = name ? join(path, 'node_modules', name) : path
      if (data === 'link') {
        fs.mkdirSync(join(path, 'node_modules'))
        fs.symlinkSync('../pkg', dir)
        dir = join(path, 'pkg')
      }
      fs.mkdirSync(dir, { recursive: true })
      const body = data === 'link' ? a : data
      fs.writeFileSync(join(dir, 'package.json'), typeof body === 'string' ? body : JSON.stringify(body))
    }
    for (const flags of [{}, { forceActual: true }, { installLinks: true },
      { global: true }, { legacyPeerDeps: true }, { ignoreMissing: true }]) {
      const tag = 'disk ' + index + ' ' + JSON.stringify(flags)
      const original = await observe(() => read(false, path, flags))
      const native = await observe(() => read(true, path, flags))
      pair(tag, original, native)
      assert(!original.error)
      counts.entries += original.result.nodes.length
    }
  }

  for (const flags of [{}, { global: true }, { ignoreMissing: true }]) {
    const path = join(base, 'gone')
    pair('missing', await observe(() => read(false, path, flags)), await observe(() => read(true, path, flags)))
  }
  const token = {}
  assert.equal(await load(base, { actualTree: token }), token)
  guard('actualTree', true)
  const local = await load(base, {})
  assert.throws(() => local.inventory.query('location', ''), { code: 'ENOTSUP' })
  guard('query', true)
  for (const opts of [{ root: token }, { filter: () => true }]) {
    await assert.rejects(load(base, opts), { code: 'ENOTSUP' })
    guard('option', true)
  }
  for (const [op, input] of [['request', []], ['actual', { path: 'relative' }], ['find', null],
    ['find', [[process.cwd(), '/', '.', 'p'], false, false, null, [null]]]]) {
    await assert.rejects(call('exec.' + op, input), { code: 'EAPIPROTOCOL' })
    guard('protocol', true)
  }
  const spec = request('p@latest')
  const manifest = { name: 'p' }
  const inventory = { query: () => [{ packageName: 'p', package: pkg('p'), pkgid: 'p@1.0.0',
    realpath: base, depth: 0 }] }
  const r = await missing({ inventory }, spec, async () => manifest)
  assert.equal(r.manifest, manifest)
  guard('missing address', true)
  process.stdout.write(JSON.stringify(counts))
}

main()
