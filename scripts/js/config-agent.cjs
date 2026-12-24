'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { bind } = require('../../workspaces/config-agent.cjs')
const Definition = require('../../workspaces/config/lib/definitions/definition.js')
const ci = require('../../workspaces/config-ci.cjs')
const old = createRequire(resolve(process.argv[2], 'package.json'))
const oldCI = old('ci-info')
const original = old('@npmcli/config/lib/definitions').definitions
const tag = '@npmcli/config/lib/definitions/definition.js'
const names = ['user-agent', 'workspace', 'workspaces']
const table = {}
for (const name of names) {
  table[name] = { flatten: bind(name, table) }
}
assert.equal(bind('other', table), undefined)
const template = 'npm/{nPm-VERSION} node/{NODE-VERSION} {platform} {Arch} workspaces/{workspaces} {CI}'
const tests = async (compare, protect) => {
  const check = async (key, data, fail = false) => {
    const r = await compare(tag, (C, opts, effects) => {
      process.env.npm_config_user_agent = 'before'
      const defs = C === Definition ? table : original
      const input = new Proxy(data, { get (obj, prop) { effects.push(['read', prop]); return obj[prop] } })
      const output = {}
      const dst = new Proxy(output, {
        get (obj, prop) { effects.push(['get', prop]); return obj[prop] },
        set (obj, prop, v) { effects.push(['set', prop, v]); obj[prop] = v; return true },
      })
      try {
        return defs[key].flatten(key, input, dst)
      } finally {
        effects.push(['final', output, process.env.npm_config_user_agent])
      }
    })
    assert.equal(!!r.state.error, fail)
  }

  for (const [vendor, hosted] of [['GitHub Actions', true], ['Other CI', false], [null, true], ['A B', true]]) {
    for (const ref of [ci, oldCI]) {
      ref.name = vendor
      ref.GITHUB_ACTIONS = hosted
    }
    for (const server of ['https://GitHub.com/ ', 'https://a.GHE.com:444/path',
      'http://ghe.com/', 'https://x.example.org/', 'broken', 'urn:invalid',
      '\uFEFFhttps://GitHub.com\uFEFF', 'wss:/ghe.com', 'file://localhost/readme', 'data:notes://github.com',
      'http://ghe\n.com', 'https://GitHub。CoM', 'https://git%68ub.com', 'https://example．ghe．com',
      'http://[::1']) {
      process.env.GITHUB_SERVER_URL = server
      for (const runner of ['github-hosted', ' self-hosted\n', 'other']) {
        process.env.RUNNER_ENVIRONMENT = runner
        for (const [i, key] of names.entries()) {
          await check(key, { 'user-agent': template, 'npm-version': '12.2.3',
            workspaces: [false, true, null][i], workspace: i === 2 ? [] : ['w'] })
        }
      }
    }
  }
  for (const value of [' \t' + template + '\u2000', '{arch}{ARCH}{ci}{ci}', '{{node-version}/{npm-version}}',
    'a{{ci} {} {ci {arch}', '中文 {ci}/{platform}', '\ufeff', '{unmatched', '{npm-version}{workspaces}']) {
    for (const version of ['{platform}', '$&', "$$$&$`$'", '$1', null, undefined, 15, '1.2.3', () => 'fn']) {
      await check('workspaces', { 'user-agent': value, 'npm-version': version, workspaces: false })
    }
  }
  for (const v of [null, undefined, 1, {}, []]) {
    await check('user-agent', { 'user-agent': v }, true)
  }
  await check('user-agent', { 'user-agent': { replace: () => '{npm-version}' }, 'npm-version': 'from-object' })
  for (const arg of [null, [true, null, '', '', '', '', true, '', '', false],
    [null, [], '', '', '', '', false, '', '', false]]) {
    const r = await protect(tag, () => call('config.agent', arg))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-agent.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
