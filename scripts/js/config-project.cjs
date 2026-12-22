'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync, symlinkSync } = require('node:fs')
const { join, resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const tag = '@npmcli/config'
const root = process.cwd()
const fixture = (dir, files = {}, modules = []) => {
  for (const item of modules) {
    mkdirSync(join(dir, item, 'node_modules'), { recursive: true })
  }
  for (const [path, data] of Object.entries(files)) {
    const file = join(dir, path)
    mkdirSync(resolve(file, '..'), { recursive: true })
    writeFileSync(file, typeof data === 'string' ? data : JSON.stringify(data))
  }
}
const run = ({ cwd, npmPath = root, method = 'loadProjectConfig', times = 1, cli = {}, defaults = {},
  env = {}, before = {}, excludeNpmCwd = true }) => async (Config, opts, effects) => {
  const cfg = new Config({ cwd, excludeNpmCwd, npmPath, definitions: {
    workspace: { type: [String, Array] }, prefix: { type: Config.typeDefs.path.type }, tag: { type: String },
  }, env, argv: [], shorthands: {}, warn: false })
  Object.assign(cfg, before)
  Object.assign(cfg.data.get('cli').data, cli)
  Object.assign(cfg.data.get('default').data, defaults)
  for (let i = 0; i < times; i++) {
    try {
      const result = cfg[method]()
      effects.push(result instanceof Promise)
      assert.equal(await result, undefined)
    } finally {
      const c = cfg.data.get('project')
      effects.push([cfg.localPrefix, cfg.localPackage, cfg.prefix, cfg.data.get('default').data.workspace,
        c.source, c.loadError?.code, Object.entries(c.raw), Object.entries(c.data), [...cfg.sources],
        cfg.getUnknownConfigs()])
    }
  }
}

const tests = async (compare, protect) => {
  const cases = [
    [{}, []],
    [{ 'package.json': {} }, []],
    [{ 'package.json': '{' }, []],
    [{ 'a/package.json': {} }, []],
    [{}, ['a']],
    [{ 'package.json': {}, 'a/.npmrc': 'tag=q\n' }, ['a']],
    [{ 'package.json': { workspaces: ['*'] }, 'a/package.json': { name: 'a' },
      '.npmrc': 'tag=${X}\n', 'a/.npmrc': 'tag=ignored\n' }, []],
    [{ 'package.json': { workspaces: { packages: ['./a'] } }, 'a/package.json': {},
      '.npmrc': 'prefix=./dir\nunknown=123' }, []],
    [{ 'package.json': { workspaces: ['*', '!a'] }, 'a/package.json': {} }, []],
    [{ 'package.json': { workspaces: ['*', '!a', 'a'] }, 'a/package.json': {} }, []],
    [{ 'package.json': { workspaces: ['a/b'] }, 'a/package.json': '{', 'a/b/package.json': {} }, []],
    [{ 'package.json': { workspaces: ['*'] }, 'a/package.json': { name: 'pkg' },
      'other/package.json': { name: 'pkg' } }, []],
    ...['no', [1], [null], { packages: true }, true].map(workspaces => [
      { 'package.json': { workspaces }, 'a/package.json': {} }, []]),
    ...['{', 'null', 'not json'].map(text => [
      { 'package.json': { workspaces: ['*'] }, 'a/package.json': {}, 'other/package.json': text }, []]),
  ]
  for (const [i, [files, modules]] of cases.entries()) {
    const project = resolve('root-' + i)
    const cwd = join(project, 'a/b/c')
    mkdirSync(cwd, { recursive: true })
    fixture(project, files, modules)
    for (const control of [{}, { cli: { workspaces: false } }, { cli: { prefix: project } },
      { cli: { global: true } }, { defaults: { global: true } }, { defaults: { location: 'global' } },
      { defaults: { userconfig: join(project, '.npmrc') } }, { method: 'loadLocalPrefix' },
      { npmPath: project }, { before: { localPrefix: join(project, 'a') } }, { times: 2 },
      { times: 2, method: 'loadLocalPrefix' }]) {
      await compare(tag, run({ cwd, env: { X: 'works' }, ...control }))
    }
  }
  const real = resolve('real')
  fixture(real, { 'package.json': { workspaces: ['linked'] }, 'src/package.json': { name: 'a' } })
  symlinkSync('src', join(real, 'linked'))
  await compare(tag, run({ cwd: join(real, 'linked') }))
  await compare(tag, run({ cwd: 'real/src' }))
  for (const [key, args] of [['discover', [null, 0, [], ['.', null, null, true], ['/\0', null, null, true],
    ['/', 1, null, false], ['/', null, {}, true]]], ['project', [[], [false, null], 's']]]) {
    for (const arg of args) {
      const r = await protect(tag, () => call('config.' + key, arg))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('config-project.jsonl', { [tag]: candidate }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
