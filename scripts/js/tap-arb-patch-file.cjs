'use strict'

const t = require('tap')
const fs = require('node:fs')
const { open } = require('node:fs/promises')
const { join } = require('node:path')
const { createTwoFilesPatch: diff } = require('diff')
const inject = require('./fixtures/vnpm-inject.cjs')
const impl = 'arborist/lib/patch.js'
const { applyPatchToDir: apply } = require('../vnpm-adapter/workspaces/' + impl)
const change = diff('a/f', 'b/f', 'a\n', 'xyz\n')
const remove = diff('a/f', '/dev/null', 'a\n', '')
const add = name => diff('/dev/null', 'b/' + name, '', 'new\n')

t.test('multi-file failure order and missing parents', async t => {
  const cwd = t.testdir({ f: 'a\n', target: { f: 'a\n' } })
  const read = () => fs.readFileSync(join(cwd, 'f'), 'utf8')
  await apply({ cwd, patch: '--- /dev/null\n+++ /dev/null\n' })
  const suffix = '--- a/p\n+++ b/p\nbad\n'
  const plain = change.replace(/^={67}\n/, '')
  t.equal(plain.split('\n').length, 6)
  await t.rejects(apply({ cwd, patch: plain + suffix }), { message: 'Unknown line 8 "bad"' })
  t.equal(read(), 'a\n')
  await t.rejects(apply({ cwd, patch: change + suffix }), { message: 'Unknown line 9 "bad"' })
  t.equal(read(), 'a\n')
  await t.rejects(apply({ cwd, patch: change + change }), { code: 'EPATCHFAILED', file: 'f' })
  t.equal(read(), 'xyz\n')
  for (const file of ['missing/sub', 'f/sub']) {
    await t.rejects(apply({ cwd, patch: diff('a/' + file, '/dev/null', 'x\n', '') }),
      { code: 'EPATCHFAILED', file })
  }
  fs.symlinkSync('target', join(cwd, 'alias'))
  await t.rejects(apply({ cwd, patch: add('alias/new') }), { code: 'EPATCHUNSAFE', file: 'alias/new' })
  t.notOk(fs.existsSync(join(cwd, 'target/new')))
  fs.linkSync(join(cwd, 'f'), join(cwd, 'copy'))
  await t.rejects(apply({ cwd, patch: change }), { code: 'EPATCHUNSAFE', file: 'f' })
  t.equal(read(), 'xyz\n')
})

t.test('reject stale file lookups, special files, mode bits and an oversized file', async t => {
  const cwd = t.testdir({ f: 'a\n', d: {} })
  await t.rejects(apply({ cwd, patch: diff('a/d', '/dev/null', 'x\n', '') }), { code: 'EPATCHUNSAFE' })
  fs.chmodSync(join(cwd, 'f'), 0o1755)
  await t.rejects(apply({ cwd, patch: remove }), { code: 'EPATCHUNSAFE' })
  fs.chmodSync(join(cwd, 'f'), 0o644)
  fs.truncateSync(join(cwd, 'f'), 67108865)
  await t.rejects(apply({ cwd, patch: remove }), { code: 'EPATCHUNSAFE' })
  t.equal(fs.statSync(join(cwd, 'f')).size, 67108865)
})

const openWith = f => inject(impl, { 'node:fs/promises': {
  open: async (...args) => {
    const fd = await open(...args)
    f(fd)
    return fd
  },
} }).applyPatchToDir

t.test('descriptor identity, stale data and short writes', async t => {
  const cwd = t.testdir({ f: 'a\n' })
  const path = join(cwd, 'f')
  const read = () => fs.readFileSync(path, 'utf8')
  const bad = { code: 'EPATCHUNSAFE', file: 'f' }
  for (const key of ['dev', 'ino', 'ctimeNs']) {
    const modified = openWith(fd => {
      const stat = fd.stat.bind(fd)
      fd.stat = async opts => ({ ...await stat(opts), [key]: -1n })
    })
    await t.rejects(modified({ cwd, patch: change }), bad)
    t.equal(read(), 'a\n')
  }
  const vanished = openWith(fd => {
    const load = fd.readFile.bind(fd)
    fd.readFile = async encoding => {
      const text = await load(encoding)
      fs.renameSync(path, path + '.old')
      return text
    }
  })
  await t.rejects(vanished({ cwd, patch: change }), bad)
  fs.renameSync(path + '.old', path)
  const stalled = openWith(fd => { fd.write = async () => ({ bytesWritten: 0 }) })
  await t.rejects(stalled({ cwd, patch: change }), { code: 'EPATCHFAILED', cause: { message: 'short patch write' } })
  t.equal(read(), 'a\n')
  const partial = openWith(fd => {
    const write = fd.write.bind(fd)
    fd.write = (bytes, offset, length, pos) => write(bytes, offset, 1, pos)
  })
  await partial({ cwd, patch: change })
  t.equal(read(), 'xyz\n')
  const refusal = inject(impl, { 'node:fs/promises': {
    open: () => { throw Object.assign(new Error('changed path'), { code: 'ELOOP' }) },
  } })
  await t.rejects(refusal.applyPatchToDir({ cwd, patch: add('new') }), { code: 'EPATCHUNSAFE' })
  t.notOk(fs.existsSync(join(cwd, 'new')))
})

t.test('queue only the nearest parent and preserve mkdir errors', async t => {
  const cwd = t.testdir({ here: {}, file: 'payload' })
  const calls = []
  const { access, mkdir } = require('node:fs/promises')
  const patched = inject(impl, { 'node:fs/promises': {
    access: path => {
      calls.push('access')
      return access(path)
    },
    mkdir: path => {
      calls.push('mkdir')
      return mkdir(path)
    },
  } }).applyPatchToDir
  const pending = patched({ cwd, patch: add('a/b') })
  t.strictSame(calls, ['mkdir'])
  await pending
  t.equal(fs.readFileSync(join(cwd, 'a/b'), 'utf8'), 'new\n')
  calls.length = 0
  const existing = patched({ cwd, patch: add('here/e') })
  t.strictSame(calls, ['access'])
  await existing
  t.equal(fs.readFileSync(join(cwd, 'here/e'), 'utf8'), 'new\n')
  calls.length = 0
  const nested = patched({ cwd, patch: add('first/second/item') })
  t.strictSame(calls, ['access'])
  await nested
  t.strictSame(calls, ['access', 'mkdir', 'mkdir'])
  t.equal(fs.readFileSync(join(cwd, 'first/second/item'), 'utf8'), 'new\n')
  await t.rejects(patched({ cwd, patch: add('file/item') }), {
    code: 'EPATCHFAILED', cause: { code: 'EEXIST', path: join(cwd, 'file') },
  })
  t.equal(fs.readFileSync(join(cwd, 'file'), 'utf8'), 'payload')
})
