'use strict'

// Both libraries inspect the same synthetic tarball and fresh filesystem.
// Do not run any script from the package, including when ignoreScripts is absent.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { paths } = require('./fixture-paths.cjs')
const { join, resolve } = require('node:path')
const { homedir } = require('node:os')
const { inspect } = require('node:util')
const { createHash } = require('node:crypto')
const { gunzipSync } = require('node:zlib')
const { execFileSync } = require('node:child_process')
const reference = require(join(process.argv[2], 'workspaces/libnpmpack'))
const content = require(join(process.argv[2], 'node_modules/cacache/lib/content/path.js'))
const { plan } = require('../../workspaces/pack-source.cjs')
const { build } = require('../../workspaces/pack-file.cjs')
const { send, capacity } = require('../../workspaces/binary.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const base = process.cwd()
const file = resolve('file.jsonl')
const root = resolve('project')
const home = resolve('home')
const archive = join(root, 'p.tgz')
const cache = join(root, 'explicit')
const output = join(root, 'out')
const target = join(output, 's-p-1.0.0.tgz')
const hash = (alg, bytes) => createHash(alg).update(bytes)
const encode = b => b.toString('base64')
const sri = (alg, bytes) => alg + '-' + hash(alg, bytes).digest('base64')
const reset = dir => {
  fs.rmSync(dir, { recursive: true, force: true })
  fs.mkdirSync(dir, { recursive: true })
}

const sample = async version => {
  const dir = join(base, 'source')
  reset(dir)
  const scripts = Object.fromEntries(['prepare', 'prepack', 'postpack'].map(e => [e, 'echo unexpected > invoked']))
  fs.writeFileSync(join(dir, 'package.json'),
    JSON.stringify({ name: '@s/p', version, scripts, bin: 'bin.js', _resolved: '/wrong.tgz', _integrity: 'sha1-test' }))
  fs.writeFileSync(join(dir, 'bin.js'), '#!/bin/sh\nexit 0\n')
  fs.writeFileSync(join(dir, 'data'), Buffer.from([0, 128, 254, 255, 10]))
  const bytes = await reference(dir, { ignoreScripts: true, offline: true })
  return Buffer.from(bytes)
}

const snapshot = () => Object.fromEntries([root, home].flatMap(dir =>
  paths(dir).map(([name, path]) => {
    const info = fs.lstatSync(path)
    const bytes = info.isFile() ? (info.size > capacity ? info.size : encode(fs.readFileSync(path))) :
      info.isSymbolicLink() ? fs.readlinkSync(path) : null
    return [join(dir, name).slice(base.length + 1), [info.mode, bytes]]
  })))

// Preserve the raw row. Normalize only the measured start duration and
// validated time in each independently checksummed cacache index row.
const normalize = (row, start, stop) => {
  for (const [path, record] of Object.entries(row.files)) {
    if (path.includes('/index-v5/') && record[1] !== null) {
      const [, ...lines] = Buffer.from(record[1], 'base64').toString().split('\n')
      assert(Buffer.from(record[1], 'base64').toString().startsWith('\n'))
      assert(lines.length)
      record[1] = lines.map(line => {
        const [checksum, raw] = line.split('\t')
        assert.equal(line, checksum + '\t' + raw)
        assert.equal(hash('sha1', raw).digest('hex'), checksum)
        const item = JSON.parse(raw)
        assert.equal(raw, JSON.stringify(item))
        assert(Number.isSafeInteger(item.time) && item.time >= start && item.time <= stop)
        return raw.replace(`"time":${item.time}`, '"time":0')
      })
    }
  }
  for (const event of row.logs) {
    if (event[0] === 'http' && event[1] === 'cache') {
      const match = event[2].match(/ (\d+)ms \(cache hit\)$/)
      assert(match && Number(match[1]) <= stop - start)
      event[2] = event[2].replace(/ \d+ms \(cache hit\)$/, ' 0ms (cache hit)')
    }
  }
  return row
}

const data = bytes => ({
  bytes: encode(bytes), keys: Object.keys(bytes).filter(key => !/^\d+$/.test(key)),
  integrity: bytes.integrity, resolved: bytes.resolved, from: bytes.from,
})

let direct = 0
let failed = 0
let contrasts = 0
let writes = 0
let protection = 0
let first, next
const candidate = async (spec, config) => {
  const entry = await plan(spec, config)
  assert.equal(entry.type, 'file')
  return build(entry, config)
}
const run = async (original, test) => {
  const { spec = './p.tgz', body = first, opts = {}, setup, onRead } = test
  reset(root)
  reset(home)
  fs.mkdirSync(output)
  if (body) {
    fs.writeFileSync(archive, body)
  }
  const config = { packDestination: output, ...opts }
  const start = Date.now()
  setup?.()
  const logs = []
  const listener = (...event) => {
    logs.push(event)
    if (event[0] === 'http' && event[1] === 'cache') {
      onRead?.()
    }
  }
  const row = { logs }
  process.chdir(root)
  process.on('log', listener)
  try {
    const bytes = original ? await reference(spec, config) : await candidate(spec, config)
    assert(Buffer.isBuffer(bytes))
    row.ok = data(bytes)
  } catch (error) {
    if (error instanceof assert.AssertionError) {
      throw error
    }
    row.error = { name: error.name, code: error.code, message: error.message, keys: Object.keys(error),
      properties: JSON.parse(JSON.stringify(error)) }
  } finally {
    process.removeListener('log', listener)
    process.chdir(base)
  }
  const stop = Date.now()
  row.files = snapshot()
  fs.appendFileSync(file, JSON.stringify({ original, spec, config, row, start, stop }) + '\n')
  return normalize(row, start, stop)
}

// A rejected extractor can still own libuv filesystem requests. Record
// the original return-time observation first. Drain outstanding callbacks
// with the same HOME still present, before starting the other library.
let drained = 0
const idle = async (original, test) => {
  const late = []
  const log = (...args) => late.push(args)
  process.on('log', log)
  try {
    await new Promise(resolve => process.once('beforeExit', resolve))
  } finally {
    process.off('log', log)
  }
  const files = snapshot()
  const serial = process.argv[3] === '--serial'
  const row = { original, test, serial, late, files }
  fs.appendFileSync(resolve('pool.jsonl'), JSON.stringify(row) + '\n')
  assert.deepStrictEqual(late, [])
  drained++
  return files
}

const compare = async (test, expected) => {
  const serial = process.argv[3] === '--serial'
  const a = await run(true, test)
  if (serial) {
    assert.deepStrictEqual(await idle(true, test), a.files)
  }
  const b = await run(false, test)
  if (serial) {
    assert.deepStrictEqual(await idle(false, test), b.files)
  }
  assert.deepStrictEqual(b, a, inspect({ direct, test, a, b }, { depth: 7, maxStringLength: 140 }))
  assert.equal(a.error?.code, expected)
  if (expected) {
    failed++
  } else {
    assert.equal(a.ok.bytes, encode(test.body || first))
    if (test.opts?.dryRun === false) {
      assert.equal(a.files['project/out/s-p-1.0.0.tgz'][1], a.ok.bytes)
      writes++
    }
  }
  direct++
}
const deny = async (test, code) => {
  const b = await run(false, test)
  assert.equal(b.error?.code, code)
  assert(!fs.existsSync(target))
  protection++
}
// On a rejected stream, the original extractor can race tmpdir removal.
// Compare all of the same error pairs with a single libuv worker per side,
// retaining exact equality of the two full trees. Additionally run the
// default pool and account for each file that can outlive the extraction.
const rejectedStream = async (pairs, sourceFiles) => {
  assert.equal(pairs.length, 32)
  const control = JSON.parse(execFileSync(process.execPath,
    ['--no-global-search-paths', __filename, process.argv[2], '--serial'], {
      input: JSON.stringify(pairs), env: { ...process.env, UV_THREADPOOL_SIZE: '1' },
      stdio: ['pipe', 'pipe', 'inherit'],
    }))
  assert.deepStrictEqual(control, { direct: 32, failed: 32, drained: 64 })
  drained += control.drained
  direct += control.direct
  failed += control.failed
  for (const [test, code] of pairs) {
    const a = await run(true, test)
    const settled = await idle(true, test)
    const b = await run(false, test)
    assert.deepStrictEqual(await idle(false, test), b.files)
    assert.equal(a.error?.code, code)
    assert.deepStrictEqual(b.logs, a.logs)
    assert.deepStrictEqual(b.error, a.error)
    assert.equal(Object.keys(b.files).length, 6)
    const prefix = 'home/.npm/_cacache/tmp/'
    assert(!Object.keys(b.files).some(key => key.startsWith(prefix)))
    const residualFiles = files => {
      const extra = {}
      const residual = Object.keys(files).filter(key => key.startsWith(prefix))
      if (residual.length) {
        const dir = residual[0]
        assert.match(dir, /^home\/\.npm\/_cacache\/tmp\/[a-zA-Z0-9]{6}$/)
        extra[dir] = [0o40700, null]
        for (const path of residual.slice(1)) {
          assert(path.startsWith(dir + '/'))
          const name = path.slice(dir.length + 1)
          assert(Object.hasOwn(sourceFiles, name))
          extra[path] = sourceFiles[name]
        }
      }
      return extra
    }
    const extra = residualFiles(a.files)
    assert.deepStrictEqual(a, { ...b, files: { ...b.files, ...extra } })
    assert.deepStrictEqual(settled, { ...b.files, ...residualFiles(settled) })
    contrasts++
  }
}

const main = async () => {
  assert.equal(homedir(), home)
  first = await sample('1.0.0')
  if (process.argv[3] === '--serial') {
    assert.equal(process.env.UV_THREADPOOL_SIZE, '1')
    for (const [test, expected] of JSON.parse(fs.readFileSync(0))) {
      await compare(test, expected)
    }
    console.log(JSON.stringify({ direct, failed, drained }))
    return
  }
  const pairs = []
  const sourceFiles = Object.fromEntries(['bin.js', 'data', 'package.json'].map(name =>
    [name, [name === 'bin.js' ? 0o100755 : 0o100644, encode(fs.readFileSync(join(base, 'source', name)))]]))
  next = await sample('2.0.0')
  const strong = sri('sha512', first)
  const weak = sri('sha1', first)
  const bad = sri('sha512', next)
  for (const spec of [archive, './p.tgz', 'file:p.tgz', 'p.tgz', 'x@file:p.tgz',
    '@s/n@file:p.tgz', 'file:' + archive, './dir/../p.tgz']) {
    for (const opts of [{}, { cache }, { dryRun: false }, { dryRun: false, cache },
      { preferOnline: true }, { preferOnline: true, cache }, { preferOffline: true }, { offline: true },
      { foregroundScripts: true }, { ignoreScripts: true }, { allowFile: 'all' },
      { allowDirectory: 'none' }, { integrity: strong }, { cache, integrity: strong },
      { cache, integrity: weak }, { integrity: weak + '?opt' }, { integrity: bad + ' ' + strong },
      { algorithms: ['sha256'] }, { algorithms: ['sha256'], cache }, { size: first.length }]) {
      await compare({ spec, opts })
    }
    for (const [opts, code] of [[{ allowFile: 'none' }, 'EALLOWFILE'],
      [{ allowFile: 'root', cache }, 'EALLOWFILE'], [{ allowFile: 'root' }, 'EALLOWFILE'],
      [{ integrity: bad }, 'EINTEGRITY'], [{ integrity: weak + ' ' + bad }, 'EINTEGRITY'],
      [{ integrity: bad, preferOnline: true }, 'EINTEGRITY'], [{ size: 1 }, 'EBADSIZE'],
      [{ dryRun: false, packDestination: join(output, 'missing') }, 'ENOENT']]) {
      if (code === 'EBADSIZE' || code === 'EINTEGRITY') {
        pairs.push([{ spec, opts }, code])
      } else {
        await compare({ spec, opts }, code)
      }
    }
    for (const opts of [{}, { cache }, { integrity: strong }, { allowFile: 'root' }]) {
      await compare({ spec, opts, body: null }, 'ENOENT')
    }
  }
  await rejectedStream(pairs, sourceFiles)
  for (const opts of [{}, { cache }, { dryRun: false }, { cache, dryRun: false }]) {
    await compare({ opts, body: gunzipSync(first) })
    await compare({ opts, spec: './p# x.tgz', setup: () => fs.copyFileSync(archive, join(root, 'p# x.tgz')) })
    await compare({ opts, body: null, setup: () => fs.mkdirSync(archive) }, 'EISDIR')
    // A bare owner/repo spelling is a GitHub shorthand even with .tgz.
    for (const spec of ['missing/p.tgz', 'p.tgz/p.tgz']) {
      const npa = require(join(process.argv[2], 'node_modules/npm-package-arg'))(spec)
      const entry = await plan(spec, opts)
      assert.equal(entry.type, 'git')
      assert.equal(entry.type, npa.type)
      assert.equal(entry.from, npa.saveSpec)
      await compare({ opts: { ...opts, allowGit: 'none' }, spec }, 'EALLOWGIT')
    }
    await compare({ opts, spec: './missing/p.tgz' }, 'ENOENT')
    await compare({ opts, spec: './p.tgz/p.tgz' }, 'ENOTDIR')
    await compare({ opts, onRead: () => fs.writeFileSync(archive, next) }, opts.cache ? undefined : 'EINTEGRITY')
    await compare({ opts, onRead: () => fs.rmSync(archive, { force: true }) }, opts.cache ? undefined : 'ENOENT')
    for (const integrity of [strong + ' ' + weak, weak + ' ' + strong, weak + '?yes', strong + '?opt']) {
      await compare({ opts: { ...opts, integrity } })
    }
  }
  for (const algorithms of [['sha1'], ['sha512', 'sha1'], ['sha1', 'sha512'], ['sha256', 'sha384']]) {
    for (const integrity of [undefined, weak, strong]) {
      await compare({ opts: { cache, algorithms, integrity } })
      await compare({ opts: { cache, algorithms, integrity, preferOnline: true } })
    }
  }
  const seed = bytes => {
    const path = content(cache, strong)
    fs.mkdirSync(require('node:path').dirname(path), { recursive: true })
    fs.writeFileSync(path, bytes)
  }
  for (const body of [null, next, first]) {
    for (const dryRun of [undefined, false]) {
      const opts = { cache, integrity: strong, dryRun }
      const sample = { body, opts, setup: () => seed(first) }
      const a = await run(true, sample)
      const b = await run(false, sample)
      assert.deepStrictEqual(b, a)
      assert.equal(a.ok.bytes, encode(first))
      if (dryRun === false) {
        assert.equal(a.files['project/out/s-p-1.0.0.tgz'][1], encode(first))
        writes++
      }
      direct++
    }
  }
  await compare({ opts: { cache, integrity: strong }, setup: () => seed(next) })
  const opts = { dryRun: false }
  for (const [spec, setup, expected] of [
    ['link.tgz', () => fs.symlinkSync('p.tgz', join(root, 'link.tgz')), 'ELOOP'],
    ['./alias/p.tgz', () => fs.symlinkSync('.', join(root, 'alias')), 'EUNSAFEFILE'],
  ]) {
    const a = await run(true, { spec, setup, opts })
    const b = await run(false, { spec, setup, opts })
    assert.equal(a.ok.bytes, encode(first))
    assert.equal(b.error.code, expected)
    assert(!fs.existsSync(target))
    contrasts++
  }
  for (const body of [Buffer.from('bad'), Buffer.from([0, 255, 0])]) {
    const a = await run(true, { body, opts })
    const b = await run(false, { body, opts })
    assert.equal(a.error.code, 'TAR_BAD_ARCHIVE')
    assert.equal(a.error.properties.tarCode, a.error.code)
    assert.equal(a.error.properties.recoverable, false)
    assert(a.error.properties.cwd.startsWith(join(home, '.npm/_cacache/tmp/')))
    assert.deepStrictEqual(a.logs.map(x => x.slice(0, 2)), [['warn', 'tar'], ['silly', 'tar']])
    assert.equal(b.error.code, 'TAR_BAD_ARCHIVE')
    assert(!fs.existsSync(target))
    contrasts++
  }
  for (const integrity of ['123', '', 'unknown-wrong', 'sha512-']) {
    await deny({ opts: { ...opts, integrity } }, 'EINTEGRITY')
  }
  await deny({ opts: { ...opts, cache }, setup: () => fs.symlinkSync('out', cache) }, 'EPACKUNSAFE')
  await deny({ opts, body: null, setup: () => execFileSync('/usr/bin/mkfifo', [archive]) }, 'EUNSAFEFILE')
  await deny({ opts, setup: () => fs.truncateSync(archive, capacity + 1) }, 'EAPISIZE')
  await deny({ opts: { ...opts, cache, integrity: strong }, setup: () => {
    seed(first)
    fs.truncateSync(content(cache, strong), capacity + 1)
  } }, 'EAPISIZE')
  const meta = [null, ['sha512'], null]
  for (const args of [null, [], [cache, '', strong, meta], [cache, 'from', strong, []]]) {
    await assert.rejects(send('pack.record', args, first), { code: 'EAPIPROTOCOL' })
  }
  await assert.rejects(send('pack.record', [cache, 'from', bad, meta], first), { code: 'EINTEGRITY' })
  await assert.rejects(call('pack.begin', '/'), { code: 'EPACKUNSAFE' })
  console.log(JSON.stringify({ direct, failed, writes, contrasts, protection, drained }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
