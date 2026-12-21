'use strict'

// libnpmpack/lib/index.js: source selection, directory override refusal,
// callers of pacote.manifest and pacote.tarball. Never fetch a planned URL.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, join, dirname } = require('node:path')
const { inspect } = require('node:util')
const pinned = name => require(join(process.argv[2], 'node_modules', name))
const upstream = require(join(process.argv[2], 'workspaces/libnpmpack'))
const pacote = pinned('pacote')
const npa = pinned('npm-package-arg')
const Fetcher = pinned('pacote/lib/fetcher.js')
const source = require('../../workspaces/pack-source.cjs')
const { send } = require('../../workspaces/binary.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const app = resolve('app')
const base = { name: '@scope/p', version: '1.2.3' }
const ledger = 'pack-source.jsonl'
let direct = 0
let failed = 0
let protection = 0
let archives = 0

const run = async (original, fn) => {
  const messages = []
  const capture = (...args) => messages.push(args)
  process.on('log', capture)
  let row
  try {
    const reply = await fn()
    row = Buffer.isBuffer(reply) ? {
      bytes: reply.toString('base64'), integrity: reply.integrity, from: reply.from, resolved: reply.resolved,
      properties: Object.keys(reply).slice(reply.length),
    } : { value: reply }
  } catch (e) {
    row = { error: e.name, message: e.message, code: e.code, packages: e.packages, package: e.package,
      errno: e.errno, syscall: e.syscall, path: e.path, position: e.position }
  } finally {
    process.off('log', capture)
  }
  row.messages = messages
  fs.appendFileSync(ledger, JSON.stringify({ original, row }) + '\n')
  return row
}
const compare = async (sample, js, lean) => {
  const a = await run(true, js)
  const b = await run(false, lean)
  assert.deepStrictEqual(b, a, inspect({ direct, sample, a, b }, { depth: 7, maxStringLength: 400 }))
  if (a.error) {
    failed++
  }
  if (a.bytes) {
    archives++
  }
  direct++
}

const specification = (value, opts) => {
  const spec = npa(value)
  const get = { ...opts, _isRoot: true }
  if (spec.type === 'directory') {
    get.allowDirectory = 'all'
  }
  Fetcher.get(spec, get)
  const req = spec.subSpec || spec
  return {
    type: spec.type, registry: !!spec.registry, fetch: spec.fetchSpec ?? '',
    from: req.registry ? req.name + '@' + req.rawSpec : req.saveSpec, name: req.name ?? '', rawSpec: req.rawSpec,
    hooks: spec.type === 'directory' && !opts.ignoreScripts, write: opts.dryRun === false,
  }
}

const setup = (pkg, files) => {
  fs.rmSync(app, { recursive: true, force: true })
  fs.mkdirSync(app)
  const data = typeof pkg === 'string' ? pkg : JSON.stringify(pkg, null, 2)
  if (pkg !== undefined) {
    fs.writeFileSync(join(app, 'package.json'), data)
  }
  for (const [name, value] of Object.entries(files)) {
    const file = join(app, name)
    fs.mkdirSync(dirname(file), { recursive: true })
    fs.writeFileSync(file, value)
  }
}

const main = async () => {
  for (const raw of ['file:', 'file:.', 'file:./app', 'file:../a', 'file:~/a b',
    './', '.', '../a', 'x@file:app', '/a/b', './a.tgz', 'foo.tgz', '../a.tar.gz', 'p',
    'p@latest', 'p@~1', '@scope/pkg@1.0.0', 'r@npm:@s/p@2', 'p@npm:q',
    'github:user/project#v1', 'user/project#v2', 'git+https://example.test/u/r.git#deadbeef',
    'https://example.test/index.tgz', 'ssh://host/p', 'ftp://example.test',
    'foo bar', 'p@npm:npm:q', '@', '@pkg/']) {
    for (const allow of [undefined, 'all', 'root', 'none']) {
      for (const dryRun of [undefined, true, false, 'false', 0]) {
        const opts = { allowDirectory: allow, allowRegistry: allow, allowFile: allow, allowGit: allow,
          allowRemote: allow, dryRun, ignoreScripts: dryRun === true }
        await compare({ raw, opts }, () => specification(raw, opts), () => source.plan(raw, opts))
      }
    }
  }
  for (const pkg of [undefined, '{', 'null', '1', 'true', '{"x":}', '{"a":1,}', '{}', base,
    { ...base, scripts: { test: 2, prepare: 'exit 0' } }, { ...base, bin: './a.js' },
    { ...base, bundledDependencies: ['q'], overrides: {} }, { ...base, funding: 'x', _id: 'other' }]) {
    setup(pkg, {})
    await compare(pkg, async () => {
      const { _resolved, _from, _integrity, ...rest } = await pacote.manifest(app, { offline: true })
      return rest
    }, () => source.manifest(app, true))
  }
  const assets = { 'cli.js': '#!/bin/sh\n', 'lib/a': 'a', 'lib/b.txt': 'b', 'lib/dir/file': 'c',
    'asset.bin': Buffer.from([0, 10, 127, 128, 255]), 'README.md': 'Example\n', LICENSE: 'x',
    'test/ignored': 't', 'patches/p.patch': 'patch', 'dir/index.js': 'x', 'nested/package.json': '{}' }
  fs.writeFileSync('exclude', 'asset.bin\nlib\n')
  for (const pkg of [base, {}, { ...base, files: ['dir', 'lib/a', 'cli.js'] },
    { ...base, bin: 'cli.js', files: [] }, { ...base, bin: { c: './cli.js', b: 'lib/b.txt' } },
    { ...base, directories: { bin: 'lib' } }, { ...base, patchedDependencies: { p: 'patches/p.patch' } },
    { ...base, files: ['patches', 'dir'], patchedDependencies: { p: 'patches/p.patch' } },
    { ...base, files: ['lib/**', '!lib/a'] }]) {
    for (const extra of [{}, { '.npmignore': 'lib/a\n*.bin' }, { '.gitignore': 'test/\nlib/dir' }]) {
      setup(pkg, { ...assets, ...extra })
      fs.chmodSync(join(app, 'lib/a'), 0o751)
      fs.symlinkSync('asset.bin', join(app, 'ignored-link'))
      for (const opts of [{}, { globalIgnoreFile: resolve('exclude') }, { globalIgnoreFile: resolve('absent') },
        { prefix: app, workspaces: [join(app, 'nested')] }]) {
        await compare({ pkg, extra, opts },
          () => upstream(app, { ignoreScripts: true, ...opts }),
          async () => source.directory(app, await source.manifest(app, true), opts))
      }
    }
  }
  for (const deps of [[], ['bar'], ['baz', 'bar']]) {
    for (const key of ['bundleDependencies', 'bundledDependencies']) {
      const pkg = { ...base, overrides: { bar: '2.0.0', baz: '2.0.0' },
        dependencies: { foo: '1.0.0' }, [key]: ['foo'] }
      const depsDir = 'node_modules/foo/'
      const children = Object.fromEntries(deps.map(n => [n, '^1']))
      const files = { [depsDir + 'package.json']: JSON.stringify({ name: 'foo', version: '1.0.0',
        dependencies: children }) }
      for (const name of deps) {
        files[depsDir + 'node_modules/' + name + '/package.json'] = JSON.stringify({ name, version: '2.0.0' })
      }
      setup(pkg, files)
      await compare({ pkg, files }, () => upstream(app, { ignoreScripts: true }),
        async () => source.directory(app, await source.manifest(app, true), {}))
    }
  }
  const refuse = async (fn, code) => {
    const row = await run(false, fn)
    assert.equal(row.code, code, inspect(row))
    assert(!row.bytes)
    protection++
  }
  setup(base, { '.npm-extension.cjs': "require('node:fs').writeFileSync('executed', 'yes')" })
  await refuse(() => source.directory(app, base, {}), 'ENOTSUP')
  assert(!fs.existsSync('executed'))
  await refuse(() => source.directory(app, base, { tree: {} }), 'ENOTSUP')
  for (const args of [null, ['relative', '/', 'p', {}, true, true], ['/', '/', 'p\x00', {}, true, true]]) {
    await refuse(() => call('pack.plan', args), 'EAPIPROTOCOL')
  }
  for (const args of [null, [app, base, '/', [1], ''], [app, base, '/', ['rel'], '']]) {
    await refuse(() => send('pack.tar', args), 'EAPIPROTOCOL')
  }
  console.log(JSON.stringify({ direct, failed, archives, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
