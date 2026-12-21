'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join } = require('node:path')
const { inspect } = require('node:util')
const { call } = require('../../workspaces/bridge.cjs')

const upstream = join(process.argv[2], 'workspaces/libnpmversion/lib')
const original = { read: require(join(upstream, 'read-json.js')), write: require(join(upstream, 'write-json.js')) }
const adapter = {
  read: require('../../workspaces/libnpmversion/lib/read-json.js'),
  write: require('../../workspaces/libnpmversion/lib/write-json.js'),
}
const file = join(process.cwd(), 'manifest.json')
const other = join(process.cwd(), 'other.json')
const indent = Symbol.for('indent')
const newline = Symbol.for('newline')
const trace = 'documents.jsonl'
const snapshot = path => fs.existsSync(path)
  ? [fs.statSync(path).mode, fs.readFileSync(path).toString('base64')] : null
const reset = data => {
  for (const path of [file, other]) {
    fs.rmSync(path, { force: true })
  }
  if (data !== undefined) {
    fs.writeFileSync(file, data, { mode: 0o640 })
  }
}
let direct = 0
let failed = 0
let contrasts = 0
let protection = 0
const capture = async (lib, fn) => {
  let state
  try {
    state = { value: await fn(lib) }
  } catch (e) {
    if (e instanceof SyntaxError) {
      e.name = 'Cannot override'
      assert.equal(e.name, 'JSONParseError')
    }
    state = { error: e.name, syntax: e instanceof SyntaxError, kind: Object.prototype.toString.call(e),
      keys: Object.keys(e), code: e.code, message: e.message, position: e.position,
      systemError: e.systemError?.message, caused: e.systemError instanceof SyntaxError }
  }
  const result = { ...state, file: snapshot(file), other: snapshot(other) }
  fs.appendFileSync(trace, JSON.stringify({ original: lib === original, result }) + '\n')
  return result
}

const compare = async fn => {
  const a = await capture(original, fn)
  const b = await capture(adapter, fn)
  assert.deepStrictEqual(b, a, inspect({ direct, a, b }, { depth: 6, maxStringLength: 500 }))
  if (a.error) {
    failed++
  }
  direct++
}

const roundTrip = raw => compare(async lib => {
  reset(raw)
  const pkg = await lib.read(file)
  if (pkg === null || typeof pkg !== 'object') {
    return { pkg }
  }
  const details = { keys: Reflect.ownKeys(pkg).map(String), indent: pkg[indent], newline: pkg[newline],
    values: [indent, newline].map(k => Object.getOwnPropertyDescriptor(pkg, k)) }
  pkg.version = '4.0.0'
  const first = await lib.write(file, pkg)
  assert.equal(first, undefined)
  const after = snapshot(file)
  pkg.version = '4.0.1'
  await lib.write(file, pkg)
  return { details, after, pkg }
})

const main = async () => {
  for (const bom of ['', '\ufeff']) {
    for (const line of ['', '\r', '\n', '\r\n', '\n\n', '\r\n\n', '\n\r', '\r\r\n']) {
      for (const pad of ['', ' ', '\t ', '  \t\r\n    ', ' '.repeat(18), '\r\r']) {
        const gap = line + pad
        await roundTrip(bom + '{' + gap + '"name":"x","nested":{"_id":"x"},"_id":"y"}')
        await roundTrip(bom + ' [' + gap + '{"x":"\\ud800"},1e400,-0,9007199254740993] \n')
      }
      await roundTrip(bom + '{}' + line)
      await roundTrip(bom + '[]' + line)
    }
  }
  for (const body of [undefined, 'null', '1', 'false', 'true', '"x"', '{"a":1,"a":2,"__proto__":3}',
    Buffer.from([123, 34, 255, 34, 58, 50, 125])]) {
    await roundTrip(body)
  }
  for (const prefix of ['', '\ufeff', ' ', ' \n'.repeat(18)]) {
    for (const body of ['', '[', ']', '{', '{"x":', '{"x":}', '[1,]', '{"🐣" }', '{"x":1,}',
      'not valid', 'undefined', '🚉', 'NaN', '"\\u000"', 'true false', '"a\nb"', '1.2.3',
      '""' + 'x'.repeat(55), '[["b"' + ' '.repeat(22) + '9]]']) {
      await roundTrip(prefix + body)
    }
  }
  for (const eol of [undefined, '', '\n', '\r\n', 'XYZ\n', null, 2]) {
    for (const spacing of [undefined, '', '\t', ' '.repeat(18), 0, -3, 3, 17, null, true]) {
      await compare(async lib => {
        reset()
        const pkg = { [newline]: eol, [indent]: spacing, a: 1, b: [1, 2], _id: 'x', t: '☃' }
        const wrote = await lib.write(file, pkg)
        return { pkg, wrote }
      })
    }
  }
  for (const make of [() => ({ x: 42n }), () => ({ toJSON () { return undefined } }),
    () => ({ toJSON () { throw new Error('refuse') } }), () => ({ x: NaN }), () => null]) {
    await compare(async lib => {
      reset('old')
      return lib.write(file, make())
    })
  }
  const old = '{"name":"p"}'
  for (const op of ['change', 'replace', 'remove', 'symlink', 'hardlink']) {
    const scenario = async lib => {
      reset(old)
      const pkg = await lib.read(file)
      if (op === 'change') {
        fs.writeFileSync(file, 'other content')
      } else if (op === 'replace') {
        fs.renameSync(file, other)
        fs.writeFileSync(file, old)
      } else if (op === 'remove') {
        fs.unlinkSync(file)
      } else if (op === 'hardlink') {
        fs.linkSync(file, other)
      } else {
        fs.renameSync(file, other)
        fs.symlinkSync(other, file)
      }
      pkg.version = '3'
      return lib.write(file, pkg)
    }
    const before = await capture(original, scenario)
    const after = await capture(adapter, scenario)
    assert.equal(before.error, undefined)
    assert.deepEqual(JSON.parse(Buffer.from(before.file[1], 'base64')), { name: 'p', version: '3' })
    assert.equal(after.code, ['symlink', 'hardlink'].includes(op) ? 'EUNSAFEFILE' : 'ESTALE')
    const remain = op === 'remove' ? null : op === 'change' ? 'other content' : old
    assert.equal(after.file && Buffer.from(after.file[1], 'base64').toString(), remain)
    if (['replace', 'symlink', 'hardlink'].includes(op)) {
      assert.equal(Buffer.from(after.other[1], 'base64').toString(), old)
    }
    ++contrasts
  }
  for (const [fn, code] of [
    [() => adapter.read(file), 'ELOOP'],
    [() => adapter.write(file, { x: 1 }), 'EUNSAFEFILE'],
    [() => call('document.write', [null, false, false, false, 'x'.repeat(8192), '\n'.repeat(8192)]), 'EAPISIZE'],
    [() => call('document.write', ['invalid', true, true, true, '\n', '{}']), 'EAPIPROTOCOL'],
    [() => call('document.read', ['x', 1]), 'EAPIPROTOCOL'],
  ]) {
    reset()
    fs.writeFileSync(other, 'sentinel')
    fs.symlinkSync(other, file)
    const result = await capture(adapter, fn)
    assert.equal(result.code, code)
    assert.equal(fs.readFileSync(other, 'utf8'), 'sentinel')
    protection++
  }
  console.log(JSON.stringify({ direct, failed, contrasts, protection }))
}

main().catch(error => { console.error(error); process.exitCode = 1 })
