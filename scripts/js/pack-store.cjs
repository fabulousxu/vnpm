'use strict'

// Exercise both independent writers and both readers of the on-disk
// cache as well as the same writeFile call made by libnpmpack.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { paths } = require('./fixture-paths.cjs')
const { resolve, join } = require('node:path')
const { createHash } = require('node:crypto')
const { inspect } = require('node:util')
const cache = require(join(process.argv[2], 'node_modules/cacache'))
const { send } = require('../../workspaces/binary.cjs')
const store = require('../../workspaces/pack-store.cjs')

const root = resolve('dest')
const hash = (alg, data) => createHash(alg).update(data)
const sri = (alg, data) => alg + '-' + hash(alg, data).digest('base64')
const payload = (length, algo = 'sha512', origin = 'file:/dir') => {
  const buf = Buffer.alloc(length, Buffer.from([0, 127, 128, 255, 64, 10]))
  return Object.assign(buf, { from: origin, integrity: sri(algo, buf) })
}
const setup = () => {
  fs.rmSync(root, { force: true, recursive: true })
  fs.mkdirSync(root)
}
const snapshot = () => Object.fromEntries(paths(root).map(([p, file]) => {
  const st = fs.lstatSync(file)
  return [p, [st.mode, st.isFile() ? fs.readFileSync(file).toString('base64') :
    st.isSymbolicLink() ? fs.readlinkSync(file) : null]]
}))

let direct = 0
let failed = 0
let protection = 0
let cross = 0
const log = row => fs.appendFileSync('store.jsonl', JSON.stringify(row) + '\n')
const attempt = async (original, fn, cacheCase) => {
  const start = Date.now()
  let result
  try {
    await fn()
    result = { ok: true }
  } catch (e) {
    result = { error: e.name, code: e.code, errno: e.errno, message: e.message, syscall: e.syscall, path: e.path }
  }
  const stop = Date.now()
  const files = snapshot()
  log({ original, files, result, start, stop })
  if (cacheCase) {
    assert(result.ok, inspect(result))
    const index = Object.keys(files).filter(k => k.startsWith('index-v5/') && files[k][1] !== null)
    assert.equal(index.length, 1)
    const bucket = files[index[0]]
    const lines = Buffer.from(bucket[1], 'base64').toString().split('\n')
    assert.equal(lines.length, 2)
    assert.equal(lines[0], '')
    const [checksum, raw] = lines[1].split('\t')
    assert.equal(hash('sha1', raw).digest('hex'), checksum)
    const parsed = JSON.parse(raw)
    assert(Number.isSafeInteger(parsed.time) && parsed.time >= start && parsed.time <= stop)
    assert.equal(raw, JSON.stringify(parsed))
    bucket[1] = raw.replace(`"time":${parsed.time}`, '"time":0')
  }
  return { files, result }
}

const compareFile = async (pkg, scenario) => {
  const data = payload(1027)
  const name = (`${pkg.name}-${pkg.version}.tgz`).replace(/^@/, '').replace(/[/\\]/g, '-')
  const destination = scenario === 'nested' ? join(root, 'nested') : root
  const path = join(destination, name)
  const run = original => {
    setup()
    if (scenario === 'dir') {
      fs.mkdirSync(path)
    } else if (scenario === 'existing') {
      fs.writeFileSync(path, 'old', { mode: 0o751 })
    } else if (scenario === 'file') {
      fs.writeFileSync(join(root, 'sub'), 'x')
    }
    const dir = scenario === 'file' ? join(root, 'sub') : destination
    return attempt(original, () => original
      ? fs.promises.writeFile(resolve(dir, name), data)
      : store.write(data, pkg, dir, false))
  }
  const a = await run(true)
  const b = await run(false)
  assert.deepStrictEqual(b, a, inspect({ pkg, scenario, a, b }, { depth: 6, maxStringLength: 120 }))
  if (a.result.error) {
    failed++
  }
  direct++
}

const compareCache = async (size, from) => {
  const data = payload(size, 'sha512', from)
  const key = 'pacote:tarball:' + from
  const run = async original => {
    setup()
    const state = await attempt(original, () =>
      original ? cache.put(root, key, data) : store.put(data, root), true)
    const js = await cache.get(root, key)
    const lean = await store.get(root, data.integrity)
    assert.equal(js.integrity, data.integrity)
    assert.equal(lean.metadata, js.integrity)
    assert.deepStrictEqual(lean.body, js.data)
    assert(data.equals(js.data))
    cross++
    return state
  }
  const a = await run(true)
  const b = await run(false)
  assert.deepStrictEqual(b, a, inspect({ size, from, a, b }, { depth: 6, maxStringLength: 120 }))
  direct++
}

const refuse = async (fn, code) => {
  const before = snapshot()
  const { result, files } = await attempt(false, fn)
  assert.equal(result.code, code, inspect(result))
  assert.deepStrictEqual(files, before)
  protection++
}

const main = async () => {
  for (const name of [undefined, null, 'p', '@s/p', 'x/../../../z', 'x\\..\\a', '文@字']) {
    for (const version of [undefined, '1.0.0', 'v/1\\2']) {
      const pkg = { name, version }
      for (const scenario of ['normal', 'existing', 'dir', 'nested', 'file']) {
        await compareFile(pkg, scenario)
      }
    }
  }
  for (const n of [1, 127, 512, 1025, 16393]) {
    for (const from of ['file:/dir', 'file:/空 格', 'file:/d/../z', 'git+file:///path#abcd']) {
      await compareCache(n, from)
    }
  }
  setup()
  const target = join(root, 'p-1.tgz')
  const pkg = { name: 'p', version: '1' }
  const data = payload(17)
  for (const flag of [undefined, true, null, 0, 'false', []]) {
    await refuse(() => store.write(data, pkg, root, flag), 'EAPIPROTOCOL')
  }
  for (const input of [null, [], ['x'], [42, 'sri'], [['cache', root, ''], data.integrity]]) {
    await refuse(() => send('pack.save', input, data), 'EAPIPROTOCOL')
  }
  for (const alg of ['sha1', 'sha256', 'sha384', 'sha512']) {
    const changed = payload(321, alg)
    changed[0] ^= 1
    await refuse(() => store.write(changed, pkg, root, false), 'EINTEGRITY')
    await refuse(() => store.put(changed, root), 'EINTEGRITY')
  }
  fs.writeFileSync(join(root, 'sentinel'), 'untouched')
  fs.symlinkSync('sentinel', target)
  await refuse(() => store.write(data, pkg, root, false), 'EPACKUNSAFE')
  fs.symlinkSync(root, join(root, 'link'))
  const aliases = Array.from({ length: 41 }, (_, depth) =>
    ['link', 'sentinel', 'p-1.tgz'].map(name => 'link/'.repeat(depth) + name))
  assert.deepStrictEqual(Object.keys(snapshot()), aliases.flat().sort())
  await refuse(() => store.write(data, pkg, join(root, 'link'), false), 'EPACKUNSAFE')
  await refuse(() => store.put(data, join(root, 'link/cache')), 'EPACKUNSAFE')
  await refuse(() => store.get(join(root, 'link'), data.integrity), 'EPACKUNSAFE')
  fs.unlinkSync(target)
  fs.linkSync(join(root, 'sentinel'), target)
  await store.write(data, pkg, root, false)
  assert.equal(fs.readFileSync(join(root, 'sentinel'), 'utf8'), 'untouched')
  assert(fs.readFileSync(target).equals(data))
  assert.equal(fs.statSync(target).nlink, 1)
  setup()
  await store.put(data, root)
  const file = (await cache.get.info(root, 'pacote:tarball:' + data.from)).path
  fs.writeFileSync(file, 'broken')
  await refuse(() => store.get(root, data.integrity), 'EINTEGRITY')
  await refuse(() => store.get(root, sri('sha512', 'absent')), 'ENOENT')
  await refuse(() => store.get(root, 'invalid'), 'EINTEGRITY')
  console.log(JSON.stringify({ direct, failed, cross, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
