'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync } = require('node:fs')
const { join, resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const setEnvs = require('../../workspaces/config/lib/set-envs.js')
const tag = '@npmcli/config'
const envs = '@npmcli/config/lib/set-envs.js'

const observed = (initial, effects) => new Proxy({ ...initial }, {
  set (obj, key, value) {
    effects.push([key, value])
    obj[key] = value
    return true
  },
})
const exported = (key, def, value, prior, local, inherited, definition) => (set, options, effects) => {
  const defaults = { [key]: def }
  const parent = Object.create(defaults)
  const envLayer = Object.create(parent)
  const cliLayer = Object.create(envLayer)
  if (local) {
    cliLayer[key] = value
  } else if (!inherited) {
    parent[key] = value
  }
  if (inherited) {
    envLayer[key] = prior
  }
  const env = observed({ npm_config_tag: 'before', HOME: 'old' }, effects)
  const result = set({ list: [cliLayer, envLayer], env, defaults,
    definitions: { [key]: definition }, globalPrefix: '/g', localPrefix: '/l', home: '/home',
    npmBin: '/app/bin', execPath: '/app/node' })
  return [result, Object.entries(env)]
}

const root = process.cwd()
const npmPath = resolve('app')
const cwd = resolve('config-project')
const user = resolve('user')
const invoke = (argv, env, settings) => async (Config, options, effects) => {
  const path = Config.typeDefs.path.type
  const definitions = {
    userconfig: { type: path, default: user }, prefix: { type: path },
    globalconfig: { type: path }, workspace: { type: [Array, String], default: [] },
    'global-ignore-file': { type: path }, list: { type: [Array, String], default: [] },
    n: { type: Number, default: 42 }, 'node-gyp': { type: path, default: '/bin/node-gyp' },
    global: { type: Boolean, default: false }, tag: { type: String, default: 'latest' },
    mode: { type: String, default: 'first', deprecated: 'use new' },
    editor: { type: String, default: 'vi' }, 'node-options': { type: String, default: null },
    l: { type: Boolean, default: false, exclusive: ['r'] },
    r: { type: Boolean, default: false, exclusive: ['l'] },
  }
  const managed = observed({ HOME: root, PREFIX: resolve('prefix'), ...env }, effects)
  const config = new Config({ npmPath, cwd, definitions, argv: ['node', 'cli', ...argv],
    shorthands: { v: ['--mode', 'a'], vv: ['--mode', 'b'] }, env: managed,
    flatten: (o, out) => Object.assign(out, o), warn: false, ...settings })
  const snapshot = () => [config.loaded, config.localPackage, config.localPrefix, config.globalPrefix,
    config.prefix, [...config.sources], config.getUnknownConfigs(), config.getUnknownConfigs('env'),
    Object.entries(managed), [...config.data].map(([where, layer]) => [where, layer.valid, layer.loadError?.code,
      Object.entries(layer.raw), Object.entries(layer.data)])]
  const loading = config.load()
  effects.push([loading instanceof Promise, snapshot()])
  try {
    assert.equal(await loading, undefined)
    effects.push(snapshot())
    const flat = config.flat
    config.set('tag', 'temporary', 'cli')
    effects.push([flat !== config.flat, config.get('tag'), config.find('tag'), config.flat.tag])
    config.delete('tag', 'cli')
    effects.push([config.get('tag'), config.find('tag'), config.flat.tag, config.isDefault('tag')])
    config.setEnvs()
    config.logWarnings()
    await assert.rejects(config.load(), { message: 'attempting to load npm config multiple times' })
  } finally {
    effects.push(snapshot())
  }
  return snapshot()
}

const tests = async (compare, protect) => {
  for (const key of ['tag', 'with-Dash', '_secret', '/scope/:k', '//reg/:_authToken', '@org:registry',
    'editor', 'node-options', 'node-gyp', 'npm-version', 'İ', 'private-值',
    'AΣ', 'Α_Σ', 'Α.Σ', 'A_\u0345Σ', 'AΣ\u0345Β', '𐐀Σ', 'İΣ', 'İFoo',
    'KEY', 'ΣΣΣ', 'ẞ', 'İ__K_', '_İFoo', '__IΣ', '@UK:NAME', '//TEST.invalid/:FOO_Ι']) {
    for (const [def, value, prior] of [['d', 'x', 'p'], ['d', 'd', 'x'], ['d', 'd', 'd'],
      [false, true, null], [undefined, null, false], [true, false, 0], [1, 0, -1], [null, undefined, 'x'],
      [[], [], ['a']], [['a'], ['a'], []], [[], ['a', false, 'x', null, , [1, 2]], []],
      [false, {}, null], ['d', new Date(0), 'p'], [[], [null, { key: 1 }], []]]) {
      for (const [cli, env] of [[false, false], [false, true], [true, false], [true, true]]) {
        await compare(envs, exported(key, def, value, prior, cli, env))
      }
    }
  }
  for (const definition of [{ deprecated: 'gone' }, { envExport: false }, { envExport: 0 },
    { deprecated: false }, { envExport: true }]) {
    await compare(envs, exported('tag', 'd', 'x', 'p', true, false, definition))
  }
  mkdirSync(npmPath)
  mkdirSync(cwd)
  mkdirSync(resolve('prefix/etc'), { recursive: true })
  writeFileSync(join(npmPath, 'package.json'), '{"version":"1.2.3"}')
  writeFileSync(join(npmPath, 'npmrc'), 'tag=builtin\n')
  writeFileSync(resolve('prefix/etc/npmrc'), 'tag=global\n')
  writeFileSync(user, 'tag=user\nlist[]=foo\nlist[]=bar\n')
  writeFileSync(join(cwd, 'package.json'), '{"name":"sample"}')
  writeFileSync(join(cwd, '.npmrc'), 'tag=project\nn=17\n')
  for (const argv of [[], ['--tag=q'], ['--global'], ['--no-global'], ['--mode=x'], ['-vv'],
    ['--left', 'z'], ['--n=invalid'], ['--prefix=./config-project'], ['--r', '--l'], ['--l'],
    ['--userconfig=./config-project/.npmrc'], ['--globalconfig=./user']]) {
    for (const env of [{}, { npm_config_tag: 'env', npm_config_list: 'one\n\ntwo' },
      { NPM_CONFIG_R: 'true', npm_config_extra: 'yes', npm_config__token: 'fake' }]) {
      for (const setEnvs of [true, false]) {
        await compare(tag, invoke(argv, env, { setEnvs }))
      }
    }
  }
  for (const arg of [null, 1, {}, [false], ['a', null]]) {
    const r = await protect(tag, () => call('config.export', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-env.jsonl', { [tag]: candidate, [envs]: setEnvs }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
