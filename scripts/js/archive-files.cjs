'use strict'

const fs = require('node:fs')
const { paths } = require('./fixture-paths.cjs')
const assert = require('node:assert/strict')
const { homedir } = require('node:os')
const { join, resolve } = require('node:path')
const { createHash } = require('node:crypto')
const { sri } = require('./archive-http.cjs')
const root = resolve('project')
const home = resolve('home')
const cache = join(root, '_cacache')
const out = join(root, 'out')

const reset = () => {
  assert.equal(homedir(), home)
  for (const dir of [root, home]) {
    fs.rmSync(dir, { recursive: true, force: true })
    fs.mkdirSync(dir)
  }
  fs.mkdirSync(out)
}

const capture = () => captureLinked()
const captureLinked = nested => Object.fromEntries([root, home].flatMap(dir =>
  paths(dir, nested).map(([name, path]) => {
    const st = fs.lstatSync(path)
    const value = st.isFile() ? fs.readFileSync(path).toString('base64') :
      st.isSymbolicLink() ? fs.readlinkSync(path) : null
    return [join(dir, name).slice(process.cwd().length + 1), [st.mode, value]]
  })))

// Validate every raw bucket before masking its two wall-clock fields.
// A later step can retain entries from any earlier step in the same run.
const normalize = (files, earliest, latest) => {
  for (const [path, record] of Object.entries(files)) {
    if (!path.includes('/index-v5/') || !record[1]) {
      continue
    }
    const [blank, ...lines] = Buffer.from(record[1], 'base64').toString('utf8').split('\n')
    assert.equal(blank, '')
    assert(lines.length)
    record[1] = lines.map(line => {
      const [digest, raw] = line.split('\t')
      assert.equal(line, digest + '\t' + raw)
      assert.equal(digest, createHash('sha1').update(raw).digest('hex'))
      const item = JSON.parse(raw)
      assert.equal(raw, JSON.stringify(item))
      assert(item.key.startsWith('make-fetch-happen:request-cache:'))
      assert(Number.isSafeInteger(item.time))
      assert(Number.isSafeInteger(item.metadata.time))
      assert(item.time <= latest && item.metadata.time >= earliest && item.metadata.time <= item.time)
      item.time = 0
      item.metadata.time = 0
      return JSON.stringify(item)
    })
  }
}

const make = async (pack, version) => {
  const dir = resolve('archive-input')
  fs.rmSync(dir, { recursive: true, force: true })
  fs.mkdirSync(dir)
  const scripts = Object.fromEntries(['prepack', 'prepare', 'postpack'].map(event =>
    [event, 'echo ran > proof-of-execution; exit 42']))
  fs.writeFileSync(join(dir, 'package.json'), JSON.stringify({
    name: '@s/demo', version, bin: { tool: 'tool' }, scripts,
    _integrity: 'sha1-false', _resolved: 'file:./untrusted',
  }))
  fs.writeFileSync(join(dir, 'tool'), Buffer.from([0, 128, 255, 127, 10, 65, 80]))
  const bytes = await pack(dir, { ignoreScripts: true, offline: true })
  assert.equal(bytes.integrity, sri('sha512', bytes))
  return Buffer.from(bytes)
}

module.exports = { root, cache, out, reset, capture, captureLinked, normalize, make }
