'use strict'

// Drive the same maps and options through both library entry points.
// Keep errors, names and every byte of the rendered result in the trace.
const assert = require('node:assert/strict')
const { appendFileSync, readFileSync } = require('node:fs')
const { join } = require('node:path')
const { call } = require('../../workspaces/bridge.cjs')
const upstream = join(process.argv[2], 'workspaces/libnpmdiff/lib')
const originalText = require(join(upstream, 'should-print-patch.js'))
const originalFormat = require(join(upstream, 'format-diff.js'))
const text = require('../../workspaces/libnpmdiff/lib/should-print-patch.js')
const format = require('../../workspaces/libnpmdiff/lib/format-diff.js')
const extensions = require(join(process.argv[2], 'node_modules/binary-extensions/binary-extensions.json'))
const cases = JSON.parse(readFileSync('fixture.json'))

let direct = 0
let failed = 0
let protection = 0
const run = async (original, kind, input, fn) => {
  let result
  try {
    const task = fn()
    assert(task instanceof Promise)
    result = { value: await task }
  } catch (e) {
    if (e instanceof assert.AssertionError) {
      throw e
    }
    result = { error: { name: e.name, message: e.message, details: { ...e } } }
  }
  appendFileSync('format.jsonl', JSON.stringify({ original, kind, input, result }) + '\n')
  return result
}
const compare = async (kind, input, fn) => {
  const a = await run(true, kind, input, () => fn(true))
  const b = await run(false, kind, input, () => fn(false))
  assert.deepStrictEqual(b, a, JSON.stringify({ kind, input, a, b }))
  direct++
  failed += !!a.error
  return b
}
const check = async () => {
  const classify = async (name, opts) => compare('text', [name, opts],
    older => (older ? originalText : text)(name, opts))
  for (const suffix of extensions) {
    for (const path of ['a.' + suffix, '.' + suffix, '/dir/f.' + suffix + '///', '.x.' + suffix]) {
      const result = await classify(path)
      assert.equal(typeof result.value, 'boolean')
    }
    assert.equal((await classify('f.' + suffix, { diffText: true })).value, true)
  }
  for (const name of ['', '/', '.gitignore', 'foo.JPG', 'foo.\n', 'foo.', 'a\\b.png', 'read me',
    'x.y/z', '中文', null, 3, {}, []]) {
    for (const diffText of [false, 'yes']) {
      const result = await classify(name, { diffText })
      assert.equal(!!result.error, !diffText && typeof name !== 'string')
    }
  }
  const paths = direct
  const versions = { a: '1.0.0', b: '2.0.0' }
  for (const sample of cases) {
    const invoke = older => {
      const files = new Set()
      const refs = new Map()
      for (const { name, a, b } of sample.files) {
        files.add(name)
        if (a) {
          refs.set('a/' + name, Object.freeze(a))
        }
        if (b) {
          refs.set('b/' + name, Object.freeze(b))
        }
      }
      return (older ? originalFormat : format)({ files, refs, versions, opts: sample.opts })
    }
    const output = await compare('format', sample, invoke)
    assert.equal(typeof output.value, 'string')
  }
  const formats = direct - paths
  for (const opts of [undefined, { diffText: true, color: true }, { diffNoPrefix: true },
    { diffNameOnly: true }, { diffSrcPrefix: '', diffDstPrefix: '', tagVersionPrefix: '' },
    { diffSrcPrefix: 'src/', diffDstPrefix: 'src/', color: true }]) {
    for (const name of ['lib/file.js', 'image.png/', '.x.png', 'foo 🐱']) {
      const refs = new Map([['a/' + name, { content: 'one\n', mode: '100644' }],
        ['b/' + name, { content: 'two\n', mode: '100755' }]])
      const values = { files: [name, 'missing', name], versions: {}, opts, refs }
      const output = await compare('duplicate', [name, opts], old => (old ? originalFormat : format)(values))
      assert.equal(typeof output.value, 'string')
    }
  }
  for (const args of [{}, { files: ['x'] }, { files: new Set(), refs: new Map() }]) {
    const result = await compare('shape', Object.keys(args), old => (old ? originalFormat : format)(args))
    assert.equal(!!result.error, !args.refs)
  }
  const refused = async (kind, data, fn, code = 'EAPIPROTOCOL') => {
    const out = await run(false, kind, data, fn)
    assert.equal(out.error.details.code, code)
    protection++
  }
  const opts = ['3', false, false, true, false, '', '', '']
  for (const row of [null, ['x', null], ['x', true, null], [null, null, null], ['x', ['', 1], null]]) {
    const data = [opts, 'a', 'b', [['z', ['', '100644'], null], row]]
    await refused('frame', data, () => call('diff.format', data))
  }
  for (const data of [[null, true], ['bin'], ['a', 1]]) {
    await refused('flag', data, () => call('diff.text', data))
  }
  for (const diffUnified of [1.5, Infinity, 'x']) {
    await refused('context', String(diffUnified), () => format({ opts: { diffUnified }, files: [] }), 'EDIFF')
  }
  console.log(JSON.stringify({ direct, paths, formats, failed, protection }))
}
check().catch(err => { console.error(err); process.exitCode = 1 })
