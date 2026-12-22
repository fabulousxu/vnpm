'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve, dirname, join } = require('node:path')
const { run, old } = require('./arb-live.cjs')
const { paths } = require('./fixture-paths.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arborist/lib/patch.js')
const { createTwoFilesPatch } = old('diff')
const cwd = resolve('diff-project')

const diff = (name, a, b, context = 4) =>
  createTwoFilesPatch(a === null ? '/dev/null' : 'a/' + name, b === null ? '/dev/null' : 'b/' + name,
    a ?? '', b ?? '', '', '', { context })

const snapshot = () => paths(cwd).map(([key, path]) => {
  const meta = fs.lstatSync(path)
  return [key, meta.mode, meta.nlink, meta.isFile() ? fs.readFileSync(path).toString('base64')
    : meta.isSymbolicLink() ? fs.readlinkSync(path) : null]
})

const apply = (patch, files = {}, mode = 0o755, setup) => async ({ applyPatchToDir }, effects) => {
  fs.rmSync(cwd, { recursive: true, force: true })
  fs.mkdirSync(cwd)
  for (const [name, bytes] of Object.entries(files)) {
    const file = join(cwd, name)
    fs.mkdirSync(dirname(file), { recursive: true })
    fs.writeFileSync(file, bytes, { mode })
  }
  setup?.()
  effects.push(snapshot())
  try {
    const result = applyPatchToDir({ patch, cwd })
    assert(result instanceof Promise)
    effects.push(snapshot())
    return await result
  } finally {
    effects.push(snapshot())
  }
}

const code = row => row.state.error.properties[1].find(f => f[0] === 'code')[3][1]
const tests = async (compare, protect, contrast) => {
  await compare(m => Object.keys(m))
  for (const input of ['', '文😀\r\n', 'x'.repeat(131072), Buffer.alloc(0), Buffer.from([0, 1, 255]),
    Uint8Array.from([9, 128]), null, 0, {}, undefined]) {
    await compare(m => m.patchIntegrity(input))
  }
  const texts = ['', 'a', 'a\n', 'b\n', '\n', '1\n2\n3\n', '1\n\n2', '一\n🔔\n', 'b\r\nc\r\n', 'x\nx\nx\nx']
  for (const name of ['a', 'd/当前 文件.txt', 'words/a b', 'file.js']) {
    for (const a of texts) {
      for (const b of texts) {
        for (const [content, mode] of [[a, 0o600], ['prefix\n' + a, 0o644], ['drift\n', 0o755]]) {
          await compare(apply(diff(name, a, b), { [name]: content, unrelated: 'x' }, mode))
        }
      }
      for (const [before, after] of [[a, null], [null, a]]) {
        for (const content of [null, a, 'unrelated']) {
          await compare(apply(Buffer.from(diff(name, before, after)), content === null ? {} : { [name]: content }))
        }
      }
    }
  }
  const lines = Array.from({ length: 100 }, (_, i) => String(i % 17))
  for (const context of [0, 1, 2, 3, 8, 12, 99]) {
    for (const offset of [0, 1, 7, 29, 41, 80]) {
      const before = lines.join('\n')
      const after = lines.map((v, i) => i === offset || i === offset + 16 ? 'change' : v).join('\n')
      const patch = diff('one', before, after, context)
      for (const prefix of ['', 'head\n', '4\n'.repeat(19)]) {
        await compare(apply(patch, { one: prefix + before }))
      }
      await compare(apply(patch, { one: before.replaceAll('\n', '\r\n') }))
    }
  }

  const first = diff('one', 'a\n', 'b\n')
  const invalid = '--- a/p\n+++ b/p\nbad\n'
  for (const [patch, line] of [[first.replace(/^={67}\n/, ''), 8], [first, 9]]) {
    const failure = await compare(apply(patch + invalid, { one: 'a\n' }))
    assert.equal(failure.state.error.message, 'Unknown line ' + line + ' "bad"')
    assert.deepEqual(failure.effects[0], failure.effects[2])
  }
  const second = diff('two', null, 'second\n')
  const last = diff('one', 'b\n', null)
  for (const patch of [first + second + last, second + second, first + first, first + last,
    second + diff('d/file', null, 'abc'), diff('sub/file', 'before', 'after'),
    '', 'plain text\n', '\n', '--- /dev/null\n+++ /dev/null\n', '--- a/one\n+++ b/one\n',
    '--- a/one\n+++ b/one\n@@ -1,2 +1,1 @@\n-a\n+b\n', '--- a/one\n+++ b/one\nbad\n',
    second + '--- a/one\n+++ b/one\n@@ -1 +1,3 @@\n-a\n+x\n',
    diff('one/b', null, 'h\n'), diff('one/b', 'b\n', null),
    diff('../unused', null, 'n\n'), diff('..hidden', null, 'n\n'),
    diff('one', 'a\n', '').replace('a/one', 'a/other'), null, 42]) {
    for (const files of [{}, { one: 'a\n' }, { one: 'changed\n', two: 'here\n' }]) {
      await compare(apply(patch, files))
    }
  }
  // All links and both endpoints stay in this disposable fixture.
  for (const [name, src, setup] of [
    ['a', 'target', () => fs.symlinkSync('target', join(cwd, 'a'))],
    ['a', 'target', () => fs.linkSync(join(cwd, 'target'), join(cwd, 'a'))],
    ['dir/a', 'inside/a', () => fs.symlinkSync('inside', join(cwd, 'dir'))],
    ['.git/name', '.git/name'], ['alias/../target', 'target'], ['file:part', 'file:part'],
  ]) {
    const { js, candidate } = await contrast(apply(diff(name, 'x', 'y'), { [src]: 'x' }, 0o644, setup))
    assert.equal(js.state.promise, true)
    assert.deepEqual(js.effects[0], js.effects[1])
    assert.notDeepEqual(js.effects[0], js.effects[2])
    assert.equal(code(candidate), 'EPATCHUNSAFE')
    assert.deepEqual(candidate.effects[0], candidate.effects[1])
    assert.deepEqual(candidate.effects[0], candidate.effects[2])
  }
  for (const bad of [null, [], ['parse', 0], ['inspect', {}], ['apply', [1, 2, []], 'x'],
    ['apply', ['', '', []], null], ['inspect', ['a', 'b', [[-1, []]]]],
    ['inspect', ['a', 'b', [[0, [false]]]]], ['parse', '--- a/a\n+++ b/a\n@@ -9999999999999999 +1 @@\n-a\n+b\n']]) {
    assert.equal(code(await protect(() => call('arb.patchFile', bad))), 'EAPIPROTOCOL')
  }
}

run('arb-patch-file', 'patch', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
