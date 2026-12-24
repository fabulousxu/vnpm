'use strict'

const assert = require('node:assert/strict')
const { writeFileSync, mkdirSync } = require('node:fs')
const { join, resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const tag = '@npmcli/config'
const root = process.cwd()
const npmPath = resolve('npm')
const user = resolve('user')
const global = resolve('global')
const shared = resolve('shared')
const definitions = types => ({
  prefix: { type: types.path.type },
  userconfig: { type: types.path.type, default: user },
  globalconfig: { type: types.path.type },
  tag: { type: String, default: 'tag' },
  other: { type: String, default: 'x' },
  mode: { type: String, default: 'normal', deprecated: 'foo\n  bar' },
  left: { type: Boolean, default: false, exclusive: ['right'] },
  right: { type: Boolean, default: false, exclusive: ['left'] },
  list: { type: [Array, String], default: [] },
  n: { type: Number, default: 3 },
  umask: { type: types.Umask.type, default: 0 },
  url: { type: types.url.type },
  'with-separator': { type: String },
})
const snapshot = (config, method) => [method, config.loaded, config.home, config.globalPrefix,
  config.prefix, [...config.sources], config.parsedArgv, config.getUnknownConfigs(), config.getUnknownConfigs('env'),
  config.getUnknownPositionals(), [...config.data].map(([key, layer]) => [key, layer.source, layer.valid,
    layer.loadError?.code, Object.getPrototypeOf(layer.raw) === null, Object.entries(layer.raw),
    Object.entries(layer.data)])]
const invoke = (steps, env = {}, argv = [], opts = {}) => async (Config, options, effects) => {
  const config = new Config({ npmPath, definitions: definitions(Config.typeDefs),
    shorthands: { d: ['--mode', 'v'], dd: ['--mode', 'more'], y: ['--right'], '💡': ['--mode', 'e'] },
    cwd: root, argv: ['node', 'npmbin', ...argv], env: { HOME: root, X: 'sub', ...env },
    setEnvs: false, warn: false, ...opts })
  for (const method of steps) {
    try {
      const result = config[method]()
      effects.push([method, result instanceof Promise])
      await result
    } finally {
      effects.push(snapshot(config, method))
    }
  }
  config.logWarnings()
  return snapshot(config, 'end')
}

const tests = async (compare, protect) => {
  mkdirSync(npmPath)
  writeFileSync(join(npmPath, 'package.json'), '{"version":"1.2.3"}')
  writeFileSync(user, 'tag=user\nother=${X}\nmode=first\n')
  writeFileSync(global, 'tag=global\nlist[]=a\nlist[]= b\n')
  writeFileSync(shared, 'other=foo\n')
  const steps = ['loadDefaults', 'loadBuiltinConfig', 'loadCLI', 'loadEnv']
  for (const platform of ['linux', 'win32']) {
    for (const execPath of ['/a/b/node', 'node', '/s/node', '//node']) {
      for (const env of [{}, { PREFIX: 'new' }, { HOME: '', DESTDIR: '/tmp/ex' },
        { PREFIX: '', DESTDIR: 'a' }]) {
        await compare(tag, invoke(['loadGlobalPrefix', 'loadHome', 'loadGlobalPrefix'], env, [], { platform, execPath }))
        await compare(tag, invoke(['loadDefaults'], env, [], { platform, execPath }))
      }
    }
  }
  for (const extra of [{}, { npmPath: resolve('no-package') }, { npmPath: resolve('broken') }]) {
    mkdirSync(resolve('broken'), { recursive: true })
    writeFileSync(resolve('broken/package.json'), '{')
    await compare(tag, invoke(['loadDefaults', 'loadDefaults'], {}, [], extra))
  }
  for (const key of ['AΣ', 'Α_Σ', 'Α.Σ', 'A_\u0345Σ', 'AΣ\u0345Β', '𐐀Σ', 'İΣ', 'İFoo',
    'KEY', 'ΣΣΣ', 'ẞ', 'İ__K_', '_İFoo', '__IΣ', '@UK:NAME', '//TEST.invalid/:FOO_Ι']) {
    const raw = 'NpM_cOnFiG_' + key
    const alias = 'npm_config_' + key.toLowerCase()
    for (const env of [{ [raw]: 'a' }, { [raw]: 'a', [alias]: 'b' },
      { [alias]: 'b', [raw]: 'a' }, { [raw]: '', [alias]: 'b' }, { [raw]: 'a', [alias]: '' }]) {
      await compare(tag, invoke(steps, env, []))
    }
  }
  for (const env of [{ npm_config_tag: 'z', NPM_CONFIG_TAG: 'y', npm_config_n: '0xff' },
    { NpM_CoNfIg_FoO: '${X}', npm_config_mode: 'name', npm_config_other: ' a ' },
    { 'npm_config_//HOST:123/p:Token_Test': 'fixture', npm_config__Foo_Bar: 'item' },
    { npm_config_with_separator: 'x', NPM_CONFIG_: 'n', npm_config_n: '', npm_config_list: 'x\n\ny' },
    { npm_config__key: 'value', npm_config__key_two: false, NPM_CONFIG_umask: '0o13' },
    { npm_config_left: 'true' }, { npm_config_right: 'yes' }, { npm_config_left: '1', npm_config_right: '0' },
    { 'npm_config_${X}': '${X?}', npm_config_globalconfig: global }, {}]) {
    for (const argv of [[], ['--left'], ['--right=false'], ['--left', '--right'], ['--tag=q', '--mode=ok']]) {
      await compare(tag, invoke(steps, env, argv))
    }
    await compare(tag, invoke(['loadEnv', 'loadEnv'], env))
  }
  for (const argv of [['--unknown', 'a', 'b'], ['--tag', 'v'], ['--ta', 'v'], ['--list=a', '--list=b'],
    ['-d', '-y'], ['-dd'], ['--', '-dd'], ['-💡'], ['--no-right', 'child'], ['--n=bad'], ['--umask=08'],
    ['--url=oops'], ['--mode=old'], ['--prefix=..'], ['--mode=x', '--unknown', 'y', '--', '-y']]) {
    await compare(tag, invoke(['loadDefaults', 'loadCLI'], {}, argv))
    await compare(tag, invoke(['loadCLI', 'loadCLI'], {}, argv))
  }
  for (const text of ['', 'unknown=${X}\ntag=b\n', 'userconfig=${HOME}/user\n',
    'left=true\nright=false\n', 'prefix=./bin\nmode=old\n', 'list[]=a\nlist[]=b\n']) {
    writeFileSync(join(npmPath, 'npmrc'), text)
    for (const [u, g] of [[user, global], [shared, shared], [user, resolve('gone')], [root, global]]) {
      const env = { npm_config_userconfig: u, npm_config_globalconfig: g }
      await compare(tag, invoke([...steps, 'loadUserConfig', 'loadGlobalConfig'], env))
    }
    await compare(tag, invoke(['loadBuiltinConfig', 'loadBuiltinConfig']))
  }
  for (const [name, args] of [['environment', [null, [false], [['k', null]]]],
    ['global', [[], [true, true, 1, false]]], ['exclusive', [{}, ['env', 'x', 'y', false, null]]],
    ['register', [[], ['a', 'b', true, null], ['a', 'b', null, 0]]]]) {
    for (const arg of args) {
      const r = await protect(tag, () => call('config.' + name, arg))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('config-load.jsonl', { [tag]: candidate }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
