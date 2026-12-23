'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const { chmodSync, readFileSync, writeFileSync, statSync, readdirSync, linkSync, symlinkSync } = require('node:fs')
const { open } = require('node:fs/promises')
const inject = require('./fixtures/vnpm-inject.cjs')
const { source } = require('../vnpm-adapter/workspaces/arb-bin-file.cjs')
const yes = async () => true
const denied = { code: 'EUNSAFEBIN' }
const header = '#!/bin/example\r\nline\r\n'

t.test('one source shared by two link names gets one repair', async t => {
  const dir = t.testdir({ cli: header, other: 'original' })
  const file = resolve(dir, 'cli')
  const calls = []
  const a = source(dir, 'cli', async () => { calls.push('a'); return true })
  const b = source(dir, 'cli', async () => { calls.push('b'); return true })
  t.same(await Promise.all([a, b]), [true, true])
  t.same(calls, ['a', 'b'])
  t.equal(readFileSync(file, 'utf8'), '#!/bin/example\nline\r\n')
  const bits = 0o777 & ~process.umask()
  t.equal(statSync(file).mode & bits, bits)
  const other = resolve(dir, 'other')
  chmodSync(other, 0o600)
  t.equal(await source(dir, 'other', () => false), false)
  t.equal(statSync(other).mode & 0o777, 0o600)
  t.equal(await source(dir, 'other', yes), true)
  t.equal(statSync(other).mode & 0o777, bits)
  t.equal(readFileSync(other, 'utf8'), 'original')
})

t.test('directories, missing sources, link and file boundaries', async t => {
  const dir = t.testdir({ lib: { cli: 'one' }, cli: 'two', wide: '', special: '' })
  t.equal(await source(dir, 'lib', yes), true)
  t.equal(await source(dir, 'absent', yes), false)
  t.equal(await source(dir, 'missing/cli', yes), false)
  symlinkSync('lib', resolve(dir, 'alias'))
  symlinkSync('cli', resolve(dir, 'other'))
  linkSync(resolve(dir, 'cli'), resolve(dir, 'copy'))
  chmodSync(resolve(dir, 'special'), 0o1644)
  const wide = await open(resolve(dir, 'wide'), 'r+')
  await wide.truncate(67108865)
  await wide.close()
  for (const rel of ['alias/cli', 'other', 'cli', 'copy', 'special', 'wide', 'package.json']) {
    await t.rejects(source(dir, rel, () => t.fail('cannot publish ' + rel)), denied)
  }
  t.equal(readFileSync(resolve(dir, 'cli'), 'utf8'), 'two')
  t.equal(readFileSync(resolve(dir, 'lib/cli'), 'utf8'), 'one')
})

t.test('changes at open, after opening and at publication are rejected', async t => {
  const dir = t.testdir({ cli: header })
  const path = resolve(dir, 'cli')
  for (const method of ['stat', 'read']) {
    const current = inject('arb-bin-file.cjs', {
      'node:fs/promises': { open: async (...args) => {
        const file = await open(...args)
        file[method] = async () => ({ bytesRead: 0, ino: -1n })
        return file
      } },
    })
    await t.rejects(current.source(dir, 'cli', yes), denied)
  }
  await t.rejects(source(dir, 'cli', () => { writeFileSync(path, 'new'); return true }), denied)
  t.equal(readFileSync(path, 'utf8'), 'new')
  writeFileSync(path, header)
  const changed = inject('arb-bin-file.cjs', {
    'binary.cjs': { send: async () => {
      writeFileSync(path, 'replaced')
      return { body: Buffer.from('old') }
    } },
  })
  await t.rejects(changed.source(dir, 'cli', yes), denied)
  t.equal(readFileSync(path, 'utf8'), 'replaced')
  t.same(readdirSync(dir), ['cli'])
})

t.test('rename error leaves original and releases pending readers', async t => {
  const dir = t.testdir({ cli: header })
  const cause = new Error('rename')
  const failing = inject('arb-bin-file.cjs', { 'node:fs/promises': { rename: async () => { throw cause } } })
  const attempt = failing.source(dir, 'cli', yes)
  const retry = failing.source(dir, 'cli', () => false)
  t.equal(await attempt.catch(error => error), cause)
  t.equal(await retry, false)
  t.equal(readFileSync(resolve(dir, 'cli'), 'utf8'), header)
  t.same(readdirSync(dir), ['cli'])
})
