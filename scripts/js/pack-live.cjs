'use strict'

// Original libnpmpack directory flow, including the on-disk state at
// each of the three lifecycle boundaries. All shell commands are fixtures.
const assert = require('node:assert/strict')
const { resolve, join, dirname } = require('node:path')
const { inspect } = require('node:util')
const fs = require('node:fs')
const reference = require(join(process.argv[2], 'workspaces/libnpmpack'))
const cache = require(join(process.argv[2], 'node_modules/cacache'))
const { plan } = require('../../workspaces/pack-source.cjs')
const { build } = require('../../workspaces/pack-directory.cjs')
const base = process.cwd()
const root = resolve('project')
const app = join(root, 'app')
const output = join(root, 'out')
const store = resolve('store')
const record = resolve('directory.jsonl')
const pkg = { name: '@x/p', version: '1.0.0', config: { name: 'fixture' } }
const id = 'x-p-1.0.0.tgz'
const path = join(output, id)
const events = ['prepack', 'prepare', 'postpack']
const document = data => JSON.stringify(data, null, 2)
const variables = [
  'npm_lifecycle_event', 'npm_package_name', 'npm_package_version', 'npm_package_json',
  'npm_package_config_name', 'npm_package_resolved', 'npm_package_from', 'npm_package_integrity', 'EXTRA',
]
const script = 'printf "%s\\n" "' + variables.map(k => '$' + k).join('|') + '|$1|$2" >> ledger; ' +
  'if [ -e "../out/' + id + '" ]; then echo disk-present >> ledger; fi'
const scripts = Object.fromEntries(events.map(key => [key, script]))
const file = (name, content) => {
  const path = join(root, name)
  fs.mkdirSync(dirname(path), { recursive: true })
  fs.writeFileSync(path, content)
}
const snapshot = () => fs.readdirSync(root, { recursive: true }).sort().map(name => {
  const path = join(root, name)
  const stat = fs.lstatSync(path)
  return [name, stat.mode, stat.isFile() ? fs.readFileSync(path).toString('base64') :
    stat.isSymbolicLink() ? fs.readlinkSync(path) : null]
})
let direct = 0
let writes = 0
let failed = 0
let caches = 0
let protection = 0

const execute = async (original, sample) => {
  const { spec, document: content = document({ ...pkg, scripts }), options, cwd, files = {}, setup } = sample
  fs.rmSync(root, { recursive: true, force: true })
  fs.rmSync(store, { recursive: true, force: true })
  fs.mkdirSync(output, { recursive: true })
  fs.mkdirSync(app)
  if (content !== null) {
    file('app/package.json', content)
  }
  file('app/cli.js', '#!/bin/sh\nexit 0\n')
  file('app/asset', Buffer.from([255, 10, 0, 1]))
  for (const [name, data] of Object.entries(files)) {
    file(name, data)
  }
  setup?.()
  const opts = { packDestination: output, ...options }
  const observations = []
  const log = (...args) => observations.push(['log', ...args])
  const input = (...args) => observations.push(['input', ...args])
  process.on('log', log)
  process.on('input', input)
  process.chdir(cwd || app)
  let result
  try {
    const tarball = original ? await reference(spec, opts) :
      await build(await plan(spec === undefined ? 'file:.' : spec, opts), opts)
    assert(Buffer.isBuffer(tarball))
    result = { bytes: tarball.toString('base64'), integrity: tarball.integrity, from: tarball.from,
      resolved: tarball.resolved, fields: Object.keys(tarball).slice(tarball.length) }
  } catch (e) {
    if (e instanceof assert.AssertionError) {
      throw e
    }
    result = { error: e.name, message: e.message, ...e }
  } finally {
    process.chdir(base)
    process.off('log', log)
    process.off('input', input)
  }
  const row = { result, observations, files: snapshot() }
  if (opts.cache && fs.existsSync(opts.cache)) {
    const entry = await cache.get(opts.cache, 'pacote:tarball:file:' + app)
    row.cached = { bytes: entry.data.toString('base64'), integrity: entry.integrity, size: entry.size }
    assert.equal(entry.integrity, result.integrity)
    assert.equal(row.cached.bytes, result.bytes)
  }
  fs.appendFileSync(record, JSON.stringify({ original, row }) + '\n')
  return row
}

const compare = async sample => {
  const a = await execute(true, sample)
  const b = await execute(false, sample)
  assert.deepStrictEqual(b, a, inspect({ direct, sample, a, b }, { depth: 7, maxStringLength: 144 }))
  if (a.result.error) {
    ++failed
  }
  if (a.cached) {
    ++caches
  }
  if (a.result.bytes && fs.existsSync(path)) {
    ++writes
    assert.equal(fs.readFileSync(path).toString('base64'), a.result.bytes)
  }
  ++direct
  return a
}

const foreground = (id, dryRun) => {
  const options = { foregroundScripts: true, dryRun }
  if (id === 'syntax') {
    return { options: { ...options, args: ['one', 'two words'] } }
  }
  const output = 'echo "$npm_lifecycle_event"; echo "$npm_package_version" >&2'
  const commands = events.map(e => [e, output + (e === id ? '; exit 23' : '')])
  return { document: document({ ...pkg, scripts: Object.fromEntries(commands) }), options }
}
const streams = (id, dryRun) => {
  const run = label => {
    const args = ['--no-global-search-paths', __filename, process.argv[2], label, id, String(dryRun)]
    const child = require('node:child_process').spawnSync(process.execPath, args, { timeout: 15000 })
    assert.ifError(child.error)
    assert.equal(child.signal, null)
    const row = JSON.parse(fs.readFileSync(record, 'utf8').trimEnd().split('\n').at(-1))
    assert.equal(row.original, label === 'js')
    const raw = { id, dryRun, label, status: child.status, stdout: child.stdout, stderr: child.stderr }
    fs.appendFileSync('foreground.jsonl', JSON.stringify(raw) + '\n')
    return { code: child.status, stdout: child.stdout, stderr: child.stderr, row: row.row }
  }
  const a = run('js')
  const b = run('lean')
  assert.deepStrictEqual(b, a)
  const syntax = id === 'syntax'
  const last = events.indexOf(id)
  const order = last < 0 ? events : events.slice(0, last + 1)
  assert.equal(a.code, syntax ? 2 : last < 0 ? 0 : 23)
  if (syntax) {
    assert.equal(a.row.result.event, 'prepack')
    assert.match(a.stderr.toString(), /syntax error/)
    assert.equal(a.stdout.length, 0)
  } else {
    assert.equal(a.stdout.toString(), order.join('\n') + '\n')
    assert.equal(a.stderr.toString(), '1.0.0\n'.repeat(order.length))
  }
  if (a.code) {
    failed++
  }
  if (!a.code && !dryRun) {
    writes++
    assert.equal(fs.readFileSync(path).toString('base64'), a.row.result.bytes)
  }
  direct++
}

const main = async () => {
  if (process.argv[3]) {
    const sample = foreground(process.argv[4], process.argv[5] === 'true')
    const row = await execute(process.argv[3] === 'js', sample)
    process.exitCode = row.result.code || 0
    return
  }
  for (const id of ['syntax', 'success', ...events]) {
    for (const dryRun of [false, true]) {
      streams(id, dryRun)
    }
  }
  for (const [spec, cwd] of [[undefined], ['file:'], ['.'], [app], ['./app', root], ['x@file:./app', root]]) {
    for (const dryRun of [undefined, null, 'false', 0, true, false]) {
      for (const flags of [{}, { foregroundScripts: true }, { ignoreScripts: true, allowDirectory: 'none' }]) {
        const row = await compare({ spec, cwd, options: { ...flags, dryRun } })
        assert(!row.result.error)
        assert.equal(fs.existsSync(path), dryRun === false)
        const ledger = join(app, 'ledger')
        assert.equal(fs.existsSync(ledger), !flags.ignoreScripts)
        if (!flags.ignoreScripts) {
          const lines = fs.readFileSync(ledger, 'utf8').trimEnd().split('\n')
          assert.deepStrictEqual(lines.slice(0, 3).map(line => line.split('|')[0]), events)
          assert.equal(lines.length, dryRun === false ? 4 : 3)
          if (dryRun === false) {
            assert.equal(lines[3], 'disk-present')
          }
        }
      }
    }
  }
  for (const foregroundScripts of [false, true]) {
    for (const dryRun of [false, true]) {
      for (const extra of [{ silent: true }, { cache: store }, { scriptShell: '/bin/sh' },
        { binPaths: ['/tmp/a:b'] }, { env: { EXTRA: 'prepack' } },
        { args: ['one', 'two words'] }, { cmd: 'echo "$npm_lifecycle_event" >> override' }]) {
        const sample = { options: { dryRun, foregroundScripts, ...extra } }
        if (extra.args) {
          if (!foregroundScripts) {
            const invalid = await compare(sample)
            assert.equal(invalid.result.code, 2)
            assert.equal(invalid.result.event, 'prepack')
            assert.match(invalid.result.stderr, /syntax error/)
          }
          const withArgs = script + '; printf "%s\\n" >> arguments'
          sample.document = document({ ...pkg, scripts: { ...scripts, prepack: withArgs, postpack: withArgs } })
        }
        const row = await compare(sample)
        assert(!row.result.error, inspect({ extra, result: row.result }))
        if (extra.args) {
          assert.equal(fs.readFileSync(join(app, 'arguments'), 'utf8'), 'one\ntwo words\none\ntwo words\n')
        }
      }
      for (const invalid of [{ packDestination: undefined }, { packDestination: join(root, 'missing') },
        { scriptShell: false }, { env: 1 }, { args: 1 }, { cmd: true }]) {
        await compare({ options: { dryRun, foregroundScripts, ...invalid } })
      }
      for (const event of events) {
        for (const fail of ['exit 19', foregroundScripts ? 'exit 7' : 'echo result; echo message >&2; exit 31']) {
          const value = { ...pkg, scripts: { ...scripts, [event]: script + '; ' + fail } }
          const row = await compare({ document: document(value), options: { dryRun, foregroundScripts } })
          assert.equal(row.result.event, event)
          assert.equal(fs.existsSync(path), !dryRun && event === 'postpack')
        }
      }
      const latest = { name: 'latest', version: '3.0.0', files: ['cli.js'], scripts: { postpack: 'exit 45' } }
      const middle = { name: 'before', version: '2.0.0', bin: 'cli.js',
        scripts: { prepare: script + '; cp ../latest package.json', postpack: 'exit 44' } }
      const first = { ...pkg, scripts: { prepack: script + '; cp ../middle package.json', prepare: 'exit 43',
        postpack: script } }
      const row = await compare({ document: document(first),
        files: { middle: document(middle), latest: document(latest) }, options: { dryRun, foregroundScripts } })
      assert(!row.result.error)
      assert.equal(fs.readFileSync(join(app, 'package.json'), 'utf8'), document(latest))
      assert.equal(fs.existsSync(path), !dryRun)
      for (const shape of [pkg, {}, { ...pkg, scripts: { prepare: script } },
        { ...pkg, scripts: { postpack: script } }, { ...pkg, scripts: { prepack: script } }]) {
        await compare({ document: document(shape), options: { dryRun, foregroundScripts } })
      }
    }
  }
  for (const bad of [null, '1', 'null', '{"a":}', '{']) {
    await compare({ document: bad })
  }
  for (const foregroundScripts of [false, true]) {
    for (const modify of ['rm package.json', 'echo x > package.json', 'echo null > package.json']) {
      const first = { ...pkg, scripts: { prepack: modify, postpack: 'exit 57' } }
      await compare({ document: document(first), options: { foregroundScripts } })
    }
  }
  assert.deepStrictEqual({ direct, failed, writes, caches }, { direct: 231, failed: 65, writes: 43, caches: 4 })
  for (const foregroundScripts of [false, true]) {
    for (const change of ['rm package.json 2>rm-error', 'rm -f package.json', 'echo x > package.json',
      'echo null > package.json', 'echo 1 > package.json']) {
      for (const ignoreScripts of [false, true]) {
        const mutated = { ...pkg, scripts: { prepack: 'echo before >> count',
          prepare: 'echo middle >> count; ' + change, postpack: 'echo after >> count' } }
        const row = await compare({ document: document(mutated), options: { foregroundScripts, ignoreScripts } })
        const count = join(app, 'count')
        if (ignoreScripts) {
          assert(!row.result.error)
          assert(!fs.existsSync(count))
        } else {
          assert(row.result.error)
          assert.equal(fs.readFileSync(count, 'utf8'),
            change.startsWith('rm') ? 'before\nmiddle\nmiddle\n' : 'before\nmiddle\n')
        }
      }
    }
  }
  for (const setup of [() => fs.symlinkSync('../app/asset', path),
    () => fs.symlinkSync('asset', join(app, 'package.json'))]) {
    const sample = { document: null, options: { dryRun: false }, setup }
    const row = await execute(false, { ...sample, setup: () => {
      setup()
      if (!fs.existsSync(join(app, 'package.json'))) {
        file('app/package.json', document(pkg))
      }
    } })
    assert(['EPACKUNSAFE', 'ELOOP'].includes(row.result.code), inspect(row))
    assert.deepStrictEqual(fs.readFileSync(join(app, 'asset')), Buffer.from([255, 10, 0, 1]))
    ++protection
  }
  console.log(JSON.stringify({ direct, failed, writes, caches, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
