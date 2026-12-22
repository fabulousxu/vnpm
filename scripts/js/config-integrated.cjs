'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { mkdirSync, writeFileSync } = require('node:fs')
const { createRequire } = require('node:module')
const { runCases } = require('./api-live.cjs')
const Config = require('../../workspaces/config')
const native = require('../../workspaces/config/lib/definitions')
const original = createRequire(resolve(process.argv[2], 'package.json'))('@npmcli/config/lib/definitions')
const tag = '@npmcli/config'
const table = C => C === Config ? native : original
const root = process.cwd()
const cwd = resolve('app')

const tests = async compare => {
  mkdirSync(cwd)
  writeFileSync('package.json', '{"name":"vnpm-synthetic","version":"12.2.3"}')
  writeFileSync(resolve(cwd, 'package.json'), '{"name":"sample"}')
  assert.equal(require('../../workspaces/config/lib/definitions/definitions.js'), native.definitions)
  assert.equal(Object.keys(native.definitions).length, 191)
  const run = async (fn, fails = false) => {
    const result = await compare(tag, (C, opts, effects) => {
      process.env.NODE_ENV = 'test'
      delete process.env.npm_config_user_agent
      return fn(C, table(C), effects)
    })
    assert.equal(!!result.state.error, fails)
  }
  await run((C, { definitions, flatten, ...rest }) => {
    const fns = Object.values(definitions).map(d => d.flatten).filter(Boolean)
    assert.equal(fns.length, 155)
    assert.equal(new Set(fns).size, 54)
    const ids = [...new Set(fns)]
    return [Object.keys(table(C)), flatten.name, flatten.length, Object.entries(definitions).map(([k, d]) =>
      [k, ids.indexOf(d.flatten), d.flatten?.name, d.flatten?.length,
        d.flatten && Object.hasOwn(d.flatten, 'prototype'), d.validate(), d.describe()])]
  })

  const combinations = [
    { global: true, location: 'project', 'save-prod': true, 'save-dev': true },
    { 'save-exact': true, 'save-prefix': '!',
      '//mock.invalid/:_authToken': 'synthetic', '@s:registry': 'https://mock.invalid/' },
    { dev: true, only: 'prod', 'ignore-scripts': true, omit: ['optional', 'dev'] },
    { 'save-peer': true, 'save-optional': true, 'save-bundle': true, 'package-lock': false },
    { 'save-optional': false, 'save-peer': true, 'save-dev': false, 'package-lock-only': true },
    { 'global-style': true, 'legacy-bundling': true, 'install-strategy': 'shallow' },
    { otp: 'synthetic', 'auth-type': 'web', 'fetch-timeout': 10, 'fetch-retries': 1 },
    { searchopts: 'x=2&y=3', searchlimit: 1, description: true, searchexclude: 'UPPER' },
    { 'user-agent': 'v/{npm-version}/{workspaces}', 'npm-version': '1', workspaces: false, workspace: ['p'] },
    { scope: 'demo', 'scripts-prepend-node-path': false, unknown: true, registry: 'file:///local' },
  ]
  for (const [i, item] of combinations.entries()) {
    for (const j of [0, 1, 3, 7]) {
      await run((C, { flatten }, effects) => {
        const first = structuredClone(item)
        const next = structuredClone(combinations[(i + j) % combinations.length])
        const out = flatten(first)
        effects.push(structuredClone(out), first)
        assert.equal(flatten(next, out), out)
        return [next, out, process.env.NODE_ENV, process.env.npm_config_user_agent]
      })
    }
  }
  await run((C, index) => {
    const inherited = { 'user-agent': '{workspaces}', 'npm-version': '12.2.3', include: ['dev'] }
    const obj = Object.assign(Object.create(inherited), { workspace: ['a'], production: true })
    return [index.flatten(obj), Object.entries(obj), inherited]
  })
  await run((C, index) => {
    const obj = { x: 1, userconfig: 'before', '@a:registry': 'first' }
    index.definitions.x = {
      flatten (key, input, flat) {
        input.userconfig = 'after'
        input['@a:registry'] = 'changed'
        flat.custom = input[key] + 1
      },
    }
    try {
      return [index.flatten(obj), obj]
    } finally {
      delete index.definitions.x
    }
  })
  for (const argv of [[], ['--offline'], ['-g', '--prefix', root], ['--location=global', '-S'],
    ['--no-package-lock', '--save-peer', '--save-optional'], ['--no-package-lock', '--save-peer'],
    ['--no-package-lock', '--save-optional'], ['--loglevel=silent', '-f', '--tag', 'test'],
    ['--strict-ssl=false', '--fetch-retries=2'], ['-w', 'sample', '--registry=https://example.invalid/'],
    ['--include=dev', '--omit=optional', '--ignore-scripts'], ['--user-agent=a/{npm-version}/{workspaces}']]) {
    await run(async (C, index, effects) => {
      const env = { HOME: root, PREFIX: root, npm_config_audit: 'false', npm_config_scope: 's' }
      const c = new C({ ...index, npmPath: root, cwd, env, excludeNpmCwd: true,
        argv: ['node', 'npm', '--node-gyp=synthetic-gyp', ...argv] })
      if (argv.includes('--save-peer') && argv.includes('--save-optional')) {
        let conflict
        await assert.rejects(c.load(), error => {
          conflict = [error.name, error.message, Object.entries(error), c.loaded]
          return error instanceof TypeError &&
            error.message === '--save-optional cannot be provided when using --save-peer'
        })
        return conflict
      }
      await c.load()
      const first = c.flat
      assert.equal(c.flat, first)
      effects.push([c.loaded, c.valid, c.validate(), first, env])
      c.set('save-exact', true)
      const second = c.flat
      assert.notEqual(second, first)
      c.delete('save-exact')
      assert.notEqual(c.flat, second)
      return [second, c.flat, process.env.NODE_ENV, process.env.npm_config_user_agent]
    })
  }
}

runCases('config-integrated.jsonl', { [tag]: Config }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
