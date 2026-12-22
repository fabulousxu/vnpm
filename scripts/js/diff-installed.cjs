'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join, dirname, resolve, relative } = require('node:path')
const { gunzipSync } = require('node:zlib')
const { send } = require('../../workspaces/binary.cjs')
const installed = require('../../workspaces/diff-installed.cjs')
const untar = require('../../workspaces/libnpmdiff/lib/untar.js')
const format = require('../../workspaces/libnpmdiff/lib/format-diff.js')
const npm = process.argv[2]
const lib = join(npm, 'workspaces/libnpmdiff/lib')
const older = require(join(lib, 'tarball.js'))
const oldRead = require(join(lib, 'untar.js'))
const oldFormat = require(join(lib, 'format-diff.js'))
const tar = require(join(npm, 'node_modules/tar'))
const pacote = require(join(npm, 'node_modules/pacote'))
const log = entry => fs.appendFileSync('installed.jsonl', JSON.stringify(entry) + '\n')
const file = (path, content, mode = 0o644) => {
  fs.mkdirSync(dirname(path), { recursive: true })
  fs.writeFileSync(path, content)
  fs.chmodSync(path, mode)
}
const symlink = (path, target) => {
  fs.mkdirSync(dirname(path), { recursive: true })
  fs.symlinkSync(target, path)
}
const scenarios = ['plain', 'empty', 'absent', 'nested', 'links', 'hard', 'unicode', 'mode', 'binary',
  'bundled', 'disabled', 'linked-parent', 'linked-package', 'adjacent', 'outside']
const setup = (project, location, kind) => {
  const slot = join(project, location)
  let dir = slot
  if (kind === 'linked-package') {
    dir = join(project, 'real')
    symlink(slot, relative(dirname(slot), dir))
  }
  if (kind === 'linked-parent') {
    symlink(join(project, 'node_modules', 'alias'), '../contents')
    dir = join(project, 'contents', location)
  }
  const pkg = { name: 'p', version: '1.0.0', bin: { p: 'bin.js' }, scripts: { prepare: 'echo NO > ran' } }
  const put = (name, content, mode) => file(join(dir, name), content, mode)
  fs.mkdirSync(dir, { recursive: true })
  if (kind === 'absent') {
    fs.rmdirSync(dir)
  } else if (kind !== 'empty') {
    put('bin.js', 'main')
    put('.gitignore', '*.js\n')
    put('node_modules/dummy/index.js', 'not bundled')
    switch (kind) {
      case 'nested':
        put('a/nested/file', 'nested')
        put('b/c/name', 'name')
        put('b/other', 'B')
        put('a/first', 'A')
        break
      case 'hard':
        fs.linkSync(join(dir, 'bin.js'), join(dir, 'copy'))
        fs.mkdirSync(join(dir, 'sub'))
        fs.linkSync(join(dir, 'bin.js'), join(dir, 'sub/hard'))
        break
      case 'links':
        symlink(join(dir, 'ref'), 'bin.js')
        symlink(join(dir, 'lib/second'), '../bin.js')
        symlink(join(dir, 'missing'), 'absent')
        break
      case 'unicode':
        put('中文/模块.js', '测试')
        symlink(join(dir, '跳转'), '中文/模块.js')
        put('root/' + 'p'.repeat(142), 'long')
        break
      case 'mode':
        put('raw', 'passive', 0o640)
        put('exec', 'exec', 0o751)
        fs.mkdirSync(join(dir, 'empty'), { mode: 0o700 })
        pkg.bin = 'bin.js'
        break
      case 'binary':
        put('all.bin', Buffer.from(Array.from({ length: 256 }, (_, i) => i)))
        put('more', Buffer.alloc(1025, 0xff))
        break
      case 'disabled':
        put('example', 'ignored by packlist')
        put('.npmignore', 'example\n')
        pkg.files = []
        break
      case 'bundled':
        put('node_modules/b/package.json', '{"name":"b","version":"1.0.0"}')
        put('node_modules/b/sub/data', 'inside')
        pkg.bundleDependencies = ['b']
        pkg.dependencies = { b: '1.0.0' }
        break
      case 'adjacent': {
        const base = location.includes('@') ? dirname(dirname(dir)) : dirname(dir)
        const bin = join(base, '.bin', 'p')
        symlink(bin, relative(dirname(bin), join(dir, 'bin.js')))
        break
      }
      case 'outside':
        file(join(project, 'sentinel'), 'private')
        symlink(join(dir, 'escape'), relative(dir, join(project, 'sentinel')))
        break
    }
    put('package.json', JSON.stringify(pkg))
  }
  const address = kind === 'linked-parent' ? join(project, 'node_modules/alias', location) : slot
  return { ...pkg, _resolved: address }
}
let direct = 0
let contrasts = 0
let protection = 0
let failures = 0
const patch = async (original, item) => {
  const view = await (original ? oldRead : untar)({ item, prefix: 'a/' })
  return (original ? oldFormat : format)({ ...view, versions: { a: '1', b: '2' } })
}
const compare = async (location, kind) => {
  const i = direct + contrasts
  const top = resolve('case-' + i)
  const manifest = setup(top, location, kind)
  const options = { where: top, allowDirectory: 'none' }
  const route = installed.plan(manifest, options)
  assert.equal(route.dir, manifest._resolved)
  if (kind === 'empty' || kind === 'absent') {
    for (const original of [true, false]) {
      const task = original ? older(manifest, options) : installed.archive(route, manifest)
      await assert.rejects(task, err => {
        log({ original, i, kind, location, error: [err.name, err.message, { ...err }] })
        assert(err instanceof TypeError)
        assert.deepStrictEqual([err.name, err.message, { ...err }],
          ['TypeError', 'no paths specified to add to archive', {}])
        return true
      })
    }
    direct++
    failures++
    return
  }
  const run = async original => {
    const result = original ? await older(manifest, options) : await installed.archive(route, manifest)
    assert(Buffer.isBuffer(result))
    const out = 'case-' + i + (original ? '-original' : '-vnpm') + '.tgz'
    fs.writeFileSync(out, result)
    const data = gunzipSync(result)
    const headers = []
    tar.list({ onentry: e => headers.push([e.path, e.type, e.mode, e.linkpath]) }).end(result)
    const diff = await patch(original, result)
    log({ original, i, kind, location, out, headers, diff })
    assert(!fs.existsSync(join(route.dir, 'ran')))
    return { result, data, headers, diff }
  }
  const a = await run(true)
  const b = await run(false)
  assert.equal(a.diff, b.diff)
  if (kind === 'adjacent' || kind === 'outside') {
    const index = a.headers.findIndex(h => h[1] === 'SymbolicLink')
    assert(index >= 0)
    const [link] = a.headers.splice(index, 1)
    assert.equal(link[0], kind === 'outside' ? 'package/escape' :
      location.includes('@') ? 'package/../../.bin/p' : 'package/../.bin/p')
    assert.deepStrictEqual(a.headers, b.headers)
    assert(!b.data.includes('private'))
    // All earlier members are simple USTAR records with 512-byte headers.
    const offset = a.data.indexOf(link[0] + '\0')
    assert(offset >= 0 && offset % 512 === 0)
    assert(Buffer.concat([a.data.subarray(0, offset), a.data.subarray(offset + 512)]).equals(b.data))
    contrasts++
  } else {
    assert.deepStrictEqual(a.headers, b.headers)
    assert(a.data.equals(b.data), 'tar ' + i + ': ' + kind)
    assert(a.result.equals(b.result), 'gzip ' + i + ': ' + kind)
    direct++
  }
}
const check = async () => {
  for (const location of ['node_modules/p', 'x/node_modules/p', 'node_modules/@scope/p',
    'node_modules/q/node_modules/p', 'workspace/node_modules/@scope/p', 'a/b/c/node_modules/p']) {
    for (const kind of scenarios) {
      await compare(location, kind)
    }
  }
  const archives = direct - failures
  const old = pacote.tarball
  try {
    pacote.tarball = (resolved, opts) => ({ resolved, allow: opts.allowRemote })
    for (const spec of [undefined, 'p', 'p@*', '@x/p@1', 'q@npm:p@latest', '@', 'file:./dir',
      'https://example.test/a.tgz', 'git+https://example.test/p.git']) {
      for (const resolved of ['https://registry.test/a.tgz', resolve('x/folder'), resolve('x/p.tgz'),
        resolve('node_modules/p/sub')]) {
        const manifest = { _from: spec, _resolved: resolved }
        const a = older(manifest, { allowRemote: 'none' })
        const route = installed.plan(manifest, {})
        assert.equal(route.dir, null)
        const b = { resolved, allow: route.registry ? 'all' : 'none' }
        log({ original: true, manifest, a })
        log({ original: false, manifest, b })
        assert.deepStrictEqual(b, a)
        direct++
      }
    }
  } finally {
    pacote.tarball = old
  }
  for (const [top, dir, body] of [[null, '/'], ['/', '/'], ['/', 'relative'], ['/', '/project'],
    ['/', '/node_modules/p/..'], ['relative', '/node_modules/p'], ['/', '/node_modules/p.tgz'],
    ['/', '/node_modules/p', Buffer.from('x')]]) {
    await assert.rejects(send('diff.installed', [top, dir, {}], body), e => {
      log({ original: false, top, dir, code: e.code })
      assert.equal(e.code, 'EAPIPROTOCOL')
      return true
    })
    protection++
  }
  console.log(JSON.stringify({ direct, archives, failures, contrasts, protection }))
}
check().catch(err => { console.error(err); process.exitCode = 1 })
