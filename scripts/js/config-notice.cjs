'use strict'

const assert = require('node:assert/strict')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const candidate = require('../../workspaces/config/lib/index.js')
const tag = '@npmcli/config'
const use = (warn, test) => (Config, opts, effects) => {
  const cfg = new Config({ definitions: { tag: { type: String }, known: {}, 'exact:foo': {} },
    nerfDarts: ['auth'], npmPath: process.cwd(), env: {}, argv: [], warn })
  cfg.data.get('env').source = 'environment'
  cfg.data.get('project').source = 'p/.npmrc'
  return test(cfg, effects, Config.typeDefs)
}

const tests = async (compare, protect) => {
  for (const warn of [true, false]) {
    for (const where of ['env', 'cli', 'builtin', 'user', 'project', 'global', 'publishConfig', 'special']) {
      for (const key of ['tag', 'known', 'exact:foo', 'unknown', 'toString', 'npm-version', 'global-prefix',
        'local-prefix', 'n:known', '@scope:tag', '//host/x:auth', 'auth', 'a:b:c', 'a:', ':', 'x:tag:',
        'unknown:name', 'a:b:名', '', 'raw"key']) {
        await compare(tag, use(warn, (c, effects) => {
          c.checkUnknown(where, key)
          c.checkUnknown(where, key, '')
          const first = c.getUnknownConfigs(where)
          const second = c.getUnknownConfigs(where)
          effects.push([first, first !== second, first[0] === second[0], c.getUnknownConfigs()])
          c.removeWarning(key)
          c.logWarnings()
          c.logWarnings()
          return c.getUnknownConfigs(where)
        }))
      }
    }
    for (const next of ['', null, undefined, 0, false, 'name', '--flag', 'a:b', 'unknown:one']) {
      await compare(tag, use(warn, (c, effects) => {
        c.queueWarning('a', 'first', { a: 1 })
        c.unknownHandler('a', next)
        c.unknownHandler('b', 'name')
        c.queueWarning('unknown:', 'empty')
        effects.push(c.getUnknownPositionals())
        c.removeWarning('a')
        c.removeUnknownPositional('name')
        effects.push(c.getUnknownPositionals())
        c.logWarnings()
        effects.push(c.getUnknownPositionals())
        c.logWarnings()
      }))
    }
  }
  for (const label of ['a', 'b', 'tag', 'v2', '💡']) {
    const r = await compare(tag, use(false, c => c.abbrevHandler(label, label + 'xy')))
    assert.equal(r.state.error.properties[1][0][3][1], 'EUNKNOWNCONFIG')
  }
  for (const types of [[], ['path'], ['url', 'path'], ['path', 'url'], ['Array'], ['Array', 'Boolean'],
    ['Umask'], ['Number', 'Date'], ['String'], ['Boolean', 'Boolean'], ['semver'], [null, 'Array', 'Number'],
    ['ok', 'bad', 'Array'], [false, true, 'bad'], [undefined]]) {
    for (const value of [undefined, 0, null, 'raw', ['x', false]]) {
      await compare(tag, use(true, (c, effects, defs) => {
        const spec = types.map(key => defs[key]?.type ?? key)
        c.invalidHandler('option', value, spec, 'environment', 'env')
        return c.data.get('env').valid
      }))
    }
  }
  for (const [key, samples] of [['flags', [['check', 1, []], ['check', [], [1]], ['check', [2], []],
    ['usage', true, true, false], [], 1]], ['unknown', [null, ['x', 'k', false, 1], [], {}]]]) {
    for (const arg of samples) {
      const r = await protect(tag, () => call('config.' + key, arg))
      assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
    }
  }
}

runCases('config-notice.jsonl', { [tag]: candidate }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
