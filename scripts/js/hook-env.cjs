'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const cp = require('node:child_process')
const fs = require('node:fs')

const npm = process.argv[2]
const local = createRequire(resolve(npm, 'node_modules/@npmcli/run-script/package.json'))
const original = local('./lib/make-spawn-args.js')
const packageEnv = local('./lib/package-envs.js')
const { root, verify, which, spawn } = require('../../workspaces/child.cjs')
assert.equal(typeof spawn, 'function')
assert.equal(typeof which.sync, 'function')
verify(root)
const copy = resolve('copy')
fs.cpSync(root, copy, { recursive: true })
const file = resolve(copy, 'inventory.json')
assert.throws(() => verify(file), /directory/)
fs.appendFileSync(file, '!')
assert.throws(() => verify(copy), /digest/)
fs.symlinkSync(file, resolve(copy, 'link'))
assert.throws(() => verify(copy), /entry/)

const secret = 'private-parent-only'
const run = cp.execFile
let frames = 0
cp.execFile = function (binary, argv, options, next) {
  const child = run(binary, argv, options, next)
  assert.deepEqual(argv, [])
  assert(!JSON.stringify(options.env).includes(secret))
  const end = child.stdin.end.bind(child.stdin)
  child.stdin.end = input => {
    assert(!input.includes(secret))
    frames++
    return end(input)
  }
  return child
}
const environment = require('../../workspaces/hook-env.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const sparse = [, 'hello', [], null, false, true, 0, -0, undefined, NaN, Symbol('x'), 1n]
sparse.extra = secret
const cyclic = {}
cyclic.circular = cyclic

const main = async () => {
  const entries = [
    {}, { name: 'p', version: '1.0.0', config: { a: false, b: null, c: 0 } },
    { name: '@a/x', engines: { node: '>=20' }, bin: { t: 'tools.js' } },
    { config: { a: { b: 'first' }, a_b: 'second', ignored: undefined } },
    { config: { nested: sparse, fn: () => null, toJSON () { throw Error('not serialized') } } },
    { bin: 'bin/p', config: { foo: Object.create({ inherited: true }), deep: { x: { a: 1 } } } },
  ]
  const originalPath = process.env.PATH
  process.env.VNPM_PRIVATE = secret
  let checked = 0
  for (const raw of ['.', './', '..', 'pkg', 'a/b', './a//b', '../p', 'a/b/../c', 'proj/', '/', '//', '/a/b',
    '/a/b/', '/a//b/../c', '/a b/👀', '/data/realm/.', resolve('nested')]) {
    for (const data of entries) {
      const pkg = { _id: 'p@1.2.3', secret, workspace: cyclic, toJSON () { throw Error('private') }, ...data }
      for (const paths of [{ PATH: originalPath }, { PATH: '/usr:/bin::/usr', Path: '/bin:/custom' },
        { PATH: '', path: ':/bin:' }, { PATH: '/a', PaTh: '/b:/a', Path: '/b:/c' }]) {
        const cmd = 'echo "a b"\n'
        const event = ['version', 'preversion', 'postversion'][checked % 3]
        const env = { ...paths, npm_old_version: '1', npm_new_version: '2', npm_package_json: 'fake' }
        const [, , options] = original({ cmd, env: { ...env, ...packageEnv(pkg) }, event, path: raw })
        const actual = await environment(npm, raw, event, cmd, pkg, { ...process.env, ...env })
        assert.deepStrictEqual(actual, options.env)
        checked++
      }
    }
  }
  for (const args of [[], ['add', './package.json'], ['tag', '-fm', 'v1', 'v1'],
    ['commit', '-m', '中文 "quoted"'], ['status', '--porcelain=v1', '-uno']]) {
    assert.deepEqual(await call('version.inspect', args), ['--no-replace-objects', ...args])
  }
  for (const bad of [null, 'commit', {}, [0], [true, 'X']]) {
    await assert.rejects(call('version.inspect', bad), { code: 'EAPIPROTOCOL' })
  }
  assert.equal(frames, checked + 10)
  console.log(JSON.stringify({ checked, frames, invalidTrees: 3 }))
}
main().catch(err => { console.error(err); process.exitCode = 1 })
