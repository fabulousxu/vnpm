'use strict'

const assert = require('node:assert/strict')
const { chmodSync, lstatSync, mkdirSync, readFileSync, readdirSync, writeFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { send } = require('../../workspaces/binary.cjs')
const { source } = require('../../workspaces/arb-bin-file.cjs')
const original = old('bin-links/lib/fix-bin.js')
let seq = 0

const trial = (mode, body) => async Api => {
  const dir = resolve('case-' + ++seq)
  const path = resolve(dir, 'cli')
  mkdirSync(dir)
  writeFileSync(path, body)
  chmodSync(path, mode)
  const before = lstatSync(path)
  const apply = async () => {
    if (Api === original) {
      await Api(path)
    } else {
      assert.equal(await Api(dir, 'cli', async () => true), true)
    }
    const now = lstatSync(path)
    return [now.mode, now.nlink, now.ino === before.ino, readFileSync(path).toString('hex'), readdirSync(dir)]
  }
  return [await apply(), await apply()]
}

const tests = async (compare, protect) => {
  const contents = [
    '', '#!', '#!\r\n', '#!x\r\n', 'plain\r\ntext', '#!/bin/test\nhello\r\n',
    '#!/bin/test\r\nhello\r\n', '#!\r\r\n', '#!路径\r\n', '#!one\r\ntwo\r\n',
    '#!/bin/test\r', 'a\n#!line\r\n', '\ufeff#!bin\r\n', Buffer.from([0, 255, 65, 13, 10]),
    Buffer.from([35, 33, 255, 65, 13, 10, 195, 35, 240]),
    Buffer.from([35, 33, 0, 13, 10, 0, 13, 10]),
    ...[2043, 2044, 2045, 2046, 2047].map(n => '#!' + 'x'.repeat(n) + '\r\nbody'),
  ]
  for (const mode of [0o400, 0o600, 0o640, 0o644, 0o664, 0o700, 0o744, 0o751, 0o755, 0o777]) {
    for (const body of contents) {
      const { state } = await compare(trial(mode, body))
      assert(!state.error)
    }
  }
  for (const invalid of [null, true, [], [512, 0, ''], [0, -1, ''], [44, 0, '文'],
    [0, 512, ''], [0, 1, 'x'.repeat(2049)], ['path', null]]) {
    const { state } = await protect(() => call('arb.binFile', invalid))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
  for (const path of ['package.json', '.npmrc', '.git/index', '../tool', 'dir//cli', '']) {
    const { state } = await protect(() => call('arb.binFile', ['path', path]))
    assert.equal(state.error.properties[1][0][3][1], 'EUNSAFEBIN')
  }
  for (const [arg, text] of [[null, 'ordinary'], [true, '#!x\r\n']]) {
    const { state } = await protect(() => send('arb.repairBin', arg, Buffer.from(text)))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-bin-file', 'bin-file', source, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
