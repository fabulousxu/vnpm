'use strict'

const assert = require('node:assert/strict')
const { join, resolve } = require('node:path')
const fs = require('node:fs')
const { inspect } = require('node:util')
const upstream = require(join(process.argv[2], 'workspaces/libnpmversion'))
const adapter = require('../../workspaces/libnpmversion')
const cwd = process.cwd()
const root = resolve('app')
const events = ['preversion', 'version', 'postversion']
const log = 'printf "%s\\n" "$npm_lifecycle_event|$npm_old_version|$npm_new_version|$npm_package_name|$npm_package_version|$npm_package_json|$npm_package_config_mode" >> log'
const pkg = { name: '@t/p', version: '1.2.3', _id: 'p@1.2.3', config: { mode: true } }
const pack = (data, gap = 2) => JSON.stringify(data, null, gap)
const disk = pack(pkg)
const lock = { _id: 'x', version: '1.2.3', lockfileVersion: 3,
  packages: { '': { name: 'p', version: '1.2.3', _id: 'inner' }, 'node_modules/p': { version: '0.0.9' } } }
const ledger = 'calls.jsonl'
let direct = 0
let failed = 0
let contrasts = 0

const exercise = async (fn, sample) => {
  fs.rmSync(root, { recursive: true, force: true })
  fs.mkdirSync(root)
  const { requested = 'patch', manifest = disk, meta, options = {}, provide } = sample
  const path = Object.hasOwn(sample, 'path') ? sample.path : root
  if (manifest !== null) {
    fs.writeFileSync(join(root, 'package.json'), manifest, { mode: 0o640 })
  }
  if (meta !== undefined) {
    fs.writeFileSync(join(root, 'package-lock.json'), meta)
  }
  const original = provide?.()
  const input = { ...options, path, pkg: original, ignored: {} }
  input.ignored.self = input
  const messages = []
  const note = (...args) => messages.push(['log', ...args, original?.version])
  const prompt = (...args) => messages.push(['input', ...args])
  process.on('log', note)
  process.on('input', prompt)
  let result
  if (path === undefined) {
    process.chdir(root)
  }
  try {
    result = { ok: await fn(requested, input) }
  } catch (e) {
    result = { error: e.name, message: e.message, ...e }
  } finally {
    process.chdir(cwd)
    process.off('log', note)
    process.off('input', prompt)
  }
  assert.strictEqual(input.pkg, original)
  const files = fs.readdirSync(root).sort().map(name =>
    [name, fs.statSync(join(root, name)).mode, fs.readFileSync(join(root, name)).toString('base64')])
  const row = { result, messages, files, original }
  fs.appendFileSync(ledger, JSON.stringify({ original: fn === upstream, row }) + '\n')
  return row
}
const compare = async sample => {
  const a = await exercise(upstream, sample)
  const b = await exercise(adapter, sample)
  assert.deepStrictEqual(b, a, inspect({ direct, sample, a, b }, { depth: 7 }))
  if (a.result.error) {
    failed++
  }
  direct++
}

const main = async () => {
  for (const path of [root, './app', root + '/', undefined]) {
    for (const meta of [undefined, '{', 'null', '[]', '{}', '{"packages":null}',
      '{"packages":{"":null}}', pack(lock), '\ufeff' + pack(lock, '\t').replaceAll('\n', '\r\n')]) {
      for (const options of [{}, { ignoreScripts: true, gitTagVersion: false }]) {
        await compare({ path, meta, options })
      }
    }
    for (const manifest of [null, '{', '{"a":1,}', 'null', '{}', '[]', '{"version":false}',
      '{"version":42}', '{"version":"1.2.3"}', '{"version":"not-valid"}']) {
      await compare({ path, manifest })
    }
    for (const requested of ['minor', 'invalid', '1.2.3', '1.2.3-rc.3', 'release', 'pre', null, 2, {}]) {
      await compare({ path, requested, meta: pack(lock), provide: () => ({ ...pkg }) })
    }
    for (const bad of [false, null, {}, 3]) {
      await compare({ path, options: { scriptShell: bad } })
    }
  }
  for (const scriptShell of [undefined, '/bin/sh', '/bin/bash']) {
    for (const fail of [null, ...events]) {
      const scripts = Object.fromEntries(events.map(e => [e, log + (e === fail ? '; exit 7' : '')]))
      for (const ignoreScripts of [true, false]) {
        const options = { scriptShell, ignoreScripts }
        await compare({ manifest: pack({ ...pkg, scripts }), meta: pack(lock), options })
        await compare({ provide: () => ({ ...pkg, scripts }), meta: pack(lock), options })
      }
    }
  }
  for (const preversion of ['echo other > package.json', 'rm package.json',
    'mv package.json backup; cp backup package.json', 'ln package.json backup']) {
    const scenario = { manifest: pack({ ...pkg, scripts: { preversion } }), meta: pack(lock) }
    const a = await exercise(upstream, scenario)
    const b = await exercise(adapter, scenario)
    assert.equal(a.result.ok, '1.2.4')
    assert.equal(b.result.code, preversion.startsWith('ln ') ? 'EUNSAFEFILE' : 'ESTALE')
    const record = b.files.find(([key]) => key === 'package.json')
    const data = record && Buffer.from(record[2], 'base64').toString()
    assert.equal(data, preversion.startsWith('rm ') ? undefined :
      preversion.startsWith('echo ') ? 'other\n' : scenario.manifest)
    assert.equal(fs.readFileSync(join(root, 'package-lock.json'), 'utf8'), pack(lock))
    contrasts++
  }
  console.log(JSON.stringify({ direct, failed, contrasts, protection: 0 }))
}
main().catch(e => { console.error(e); process.exitCode = 1 })
