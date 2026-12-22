'use strict'

// The public function is exercised without replacing Arborist or run-script.
// Only the two local fixture servers and the generated shell commands are used.
const assert = require('node:assert/strict')
const { join } = require('node:path')
const fs = require('node:fs')
const { suite, brief, payload, sri } = require('./archive-http.cjs')
const { root, cache, reset, capture, captureLinked, normalize } = require('./archive-files.cjs')
const prepare = require('../../workspaces/exec-cache.cjs')
const api = require('../../workspaces/libnpmexec')
const reference = require(join(process.argv[2], 'workspaces/libnpmexec'))
const pack = require(join(process.argv[2], 'workspaces/libnpmpack'))
const args = ['hi', '', 'two words', "a'b", '$PWD', 'a&b', 'a|b', '$(echo bad > trap)']
const tool = '#!/bin/sh\nprintf "%s\\000" "$PWD" "$npm_lifecycle_script" "$npm_package_name" "$@" > ledger\n'
const app = { name: 'example', version: '1.2.3', scripts: { npx: 'echo trap > trap' } }

const source = (dir, manifest) => {
  fs.mkdirSync(dir, { recursive: true })
  fs.writeFileSync(join(dir, 'package.json'), JSON.stringify(manifest))
  fs.writeFileSync(join(dir, 'cmd.js'), tool, { mode: 0o755 })
}
const archive = async manifest => {
  const path = join(process.cwd(), 'source')
  source(path, manifest)
  return Buffer.from(await pack(path, { offline: true, ignoreScripts: true }))
}

const check = async (url, second, run) => {
  let direct = 0
  let failed = 0
  let protection = 0
  const local = join(root, 'package')
  const version = '1.0.0'
  const options = { audit: false, yes: true, cache, path: root, runPath: root, registry: url + '/',
    localBin: join(root, 'node_modules/.bin'), fetchRetries: 0 }
  const registry = async (name, extra = {}) => {
    const pkg = { name, version, bin: { probe: 'cmd.js' }, ...extra }
    const bytes = await archive(pkg)
    const dist = { tarball: url + '/' + name + '/-/cli.tgz', integrity: sri('sha512', bytes) }
    const doc = [200, {}, JSON.stringify({ name, 'dist-tags': { latest: version },
      versions: { [version]: { ...pkg, dist } } })]
    return [doc, doc, payload(bytes)]
  }
  const execute = async (original, input, plan, setup) => {
    reset()
    fs.writeFileSync(join(root, 'package.json'), JSON.stringify(app))
    const npxCache = join(root, 'npx-' + direct + '-' + protection)
    const opts = { ...options, npxCache, ...input, args: [...(input.args || [])], packages: [...(input.packages || [])] }
    const links = new Map()
    await setup?.(opts, links)
    const events = []
    const inputEvent = (...args) => events.push(args)
    const started = Date.now()
    process.on('input', inputEvent)
    let record
    try {
      record = await run(original, plan, async () => {
        const value = await (original ? reference : api)(opts)
        return Buffer.from(JSON.stringify({ value, args: opts.args, packages: opts.packages, events }))
      }, () => links.size ? captureLinked(links) : capture())
    } finally {
      process.off('input', inputEvent)
    }
    normalize(record.side, started, Date.now())
    assert.equal(record.rest, 0, brief({ direct, original, error: record.error, wire: record.wire }))
    assert(!Object.keys(record.side).some(k => k.endsWith('/trap')))
    return record
  }
  const pair = async (input, plan, setup, error) => {
    const a = await execute(true, input, plan, setup)
    const b = await execute(false, input, plan, setup)
    const same = (x, y) => assert.deepStrictEqual(x, y, brief({ direct, input, x, y }))
    same(b.wire, a.wire)
    if (error) {
      assert(a.error && b.error, brief({ a: a.error, b: b.error }))
      if (typeof error === 'number') {
        same(a.error.own.code, error)
        same(b.error.own.code, error)
      } else {
        assert.match(a.error.message, error)
        same(b.error.message, a.error.message)
      }
      failed++
    } else {
      assert(a.ok && b.ok, brief({ direct, input, a: a.error, b: b.error }))
      same(b.ok, a.ok)
      const value = JSON.parse(Buffer.from(b.ok.bytes, 'base64'))
      same(value.events, [['start'], ['end']])
      same(value.value.code, 0)
      assert(b.side['project/ledger'])
    }
    for (const k of new Set([...Object.keys(a.side), ...Object.keys(b.side)])) {
      assert.deepStrictEqual(b.side[k], a.side[k], brief({ direct, input, k, a: a.side[k], b: b.side[k] }))
    }
    direct++
  }

  for (const extra of [{}, { offline: true }, { strictAllowScripts: true }, { ignoreScripts: true }]) {
    await pair({ call: 'echo called > ledger', ...extra }, [])
    await pair({ call: 'exit 7', ...extra }, [], null, 7)
    await pair({ args: ['probe', ...args], ...extra }, [], () => {
      fs.mkdirSync(options.localBin, { recursive: true })
      fs.writeFileSync(join(options.localBin, 'probe'), tool, { mode: 0o755 })
    })
    await pair({ args: ['unavailable@1.0.0', ...args], ...extra, npxCache: null,
      packages: ['unavailable@1.0.0'], offline: true }, [], null, /cache mode/)
  }

  for (const name of ['cli', '@test/cli']) {
    for (const tag of ['', '@1.0.0', '@^1']) {
      for (const extra of [{}, { strictAllowScripts: true }, { ignoreScripts: true },
        { dryRun: true }, { packageLockOnly: true }, { env: { EXTRA: 'hello' } }]) {
        const pkg = name + direct
        await pair({ args: [pkg + tag, ...args], ...extra }, await registry(pkg))
      }
    }
    for (const extra of [{}, { call: 'probe data' }, { args: ['probe', ...args] }]) {
      const pkg = name + direct
      const request = { packages: [pkg], args: extra.call ? [] : ['probe'], ...extra }
      await pair(request, await registry(pkg))
    }
    const nope = name + direct
    await pair({ args: [nope], yes: false }, (await registry(nope)).slice(0, 1), null, /canceled/)
  }
  for (const arg of [local, 'file:' + local]) {
    await pair({ args: [arg, ...args], allowDirectory: 'all', offline: true }, [], async (opts, links) => {
      source(local, { name: 'dir', version, bin: { probe: './cmd.js' } })
      const slot = await prepare(opts.npxCache, [local])
      links.set(join(slot.bin, 'probe'), join(local, 'cmd.js'))
    })
  }

  for (const step of [1, 2]) {
    const name = 'lost-' + step
    const plan = await registry(name)
    let slot
    const swapped = () => {
      fs.renameSync(slot.lock, slot.lock + '.held')
      fs.mkdirSync(slot.lock)
      fs.writeFileSync(join(slot.lock, 'owner'), 'replacement')
    }
    plan[step] = [...plan[step], swapped]
    // If the lock is replaced during the manifest read, the tarball must
    // never be requested. If it changes later, no plugin or command can run.
    const result = await execute(false, { args: [name] }, plan.slice(0, step + 1), async opts => {
      slot = await prepare(opts.npxCache, [name])
    })
    assert.equal(result.error?.own.code, 'ECOMPROMISED', brief(result.error))
    assert.equal(result.wire.length, step + 1)
    assert.equal(fs.readFileSync(join(slot.lock, 'owner'), 'utf8'), 'replacement')
    assert(!fs.existsSync(join(root, 'ledger')))
    assert(!fs.existsSync(join(slot.path, 'package.json')))
    assert(!fs.existsSync(join(slot.path, 'node_modules', name)))
    protection++
  }

  const unsafe = await execute(false, { args: ['unsafe-cache'] },
    (await registry('unsafe-cache')).slice(0, 1), opts => fs.symlinkSync(root, opts.npxCache))
  assert.equal(unsafe.error?.own.code, 'EUNSAFECACHE')
  assert(!fs.existsSync(join(root, 'ledger')))
  protection++
  const native = 'binding-check'
  const preflight = await execute(false, { args: [native], strictAllowScripts: true },
    (await registry(native, { scripts: { install: 'echo failed > trap' } })).slice(0, 2))
  assert.equal(preflight.error?.own.code, 'ESTRICTALLOWSCRIPTS', brief(preflight.error))
  assert(!fs.existsSync(join(root, 'ledger')))
  protection++
  console.log(JSON.stringify({ direct, failed, protection }))
}

suite('exec-entry.jsonl', check).catch(err => { console.error(err); process.exitCode = 1 })
