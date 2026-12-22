'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { projections } = require('../../workspaces/config-projection.cjs')
const { bind } = require('../../workspaces/config-selection.cjs')
const Definition = require('../../workspaces/config/lib/definitions/definition.js')
const { entries } = require('../../workspaces/config/catalog.json')
const original = createRequire(resolve(process.argv[2], 'package.json'))('@npmcli/config/lib/definitions')
const tag = '@npmcli/config/lib/definitions/definition.js'
const { flatten } = projections(entries.map(([k]) => k))
const native = {}
for (const [k] of entries) {
  const fn = bind(k, native, flatten)
  if (fn) {
    native[k] = { flatten: fn }
  }
}

const tests = async (compare, protect) => {
  const actions = new Set()
  const run = async (names, data, options = {}, extra = '', error = false) => {
    names.forEach(k => actions.add(k))
    const r = await compare(tag, (C, opts, effects) => {
      const table = C === Definition ? native : original.definitions
      process.env.NODE_ENV = 'test'
      const initial = structuredClone(data)
      if (extra === 'alias') {
        initial.include = initial.omit
      }
      if (extra === 'frozen') {
        Object.freeze(initial.include)
      }
      const { include, omit } = initial
      const output = structuredClone(options)
      const traced = who => ({
        get (o, k) {
          effects.push(['get', who, k])
          return o[k]
        },
        set (o, k, v) {
          effects.push(['set', who, k, v])
          o[k] = v
          return true
        },
        deleteProperty (o, k) {
          effects.push(['delete', who, k])
          return delete o[k]
        },
      })
      const obj = new Proxy(initial, traced('object'))
      const flat = new Proxy(output, traced('flat'))
      if (extra === 'switch') {
        let index = 0
        Object.defineProperty(output, 'saveType', { get () { return ['dev', 'peer', 'prod'][index++] },
          set (v) { effects.push(['saved', v]) }, configurable: true })
      }
      try {
        for (const name of names) {
          assert.equal(table[name].flatten(name, obj, flat), undefined)
        }
      } finally {
        effects.push(['end', initial, output, process.env.NODE_ENV, include, omit,
          include === initial.include, omit === initial.omit, output.omit === initial.omit])
      }
    })
    assert.equal(!!r.state.error, error, names)
  }
  const saves = ['save-dev', 'save-optional', 'save-peer', 'save-prod']
  for (const name of saves) {
    for (const old of [undefined, null, 'other', 'prod', 'dev', 'peer', 'optional', 'peerOptional']) {
      for (const enabled of [false, 1, null, 'yes']) {
        await run([name], { [name]: enabled }, { saveType: old })
      }
    }
    for (const enabled of [true, false]) {
      await run([name], { [name]: enabled }, {}, 'switch')
    }
  }
  const flags = (keys, i) => Object.fromEntries(keys.map((key, j) => [key, !!(i & (1 << j))]))
  for (let i = 0; i < 16; i++) {
    for (let j = 0; j < 4; j++) {
      const names = saves.slice(j).concat(saves.slice(0, j))
      await run(names, flags(saves, i))
      await run(names.reverse(), flags(saves, i), { saveType: 'peerOptional' })
    }
  }
  const aliases = ['omit', 'include', 'production', 'only', 'optional', 'dev', 'also']
  for (const production of [undefined, true, false, 1]) {
    for (const optional of [undefined, false, true, 1]) {
      for (const only of ['prod', 'production', 'dev', 'prodish']) {
        for (let i = 0; i < 8; i++) {
          await run(aliases.slice(0, i % 7 + 1), {
            production, optional, only, dev: !!(i & 1), also: i & 2 ? 'development' : 'x',
            include: i & 4 ? ['dev', 'dev'] : ['peer'], omit: ['dev', 'peer', 'optional', 'peer'],
          })
        }
      }
    }
  }
  await run(['omit'], {})
  await run(['omit'], { dev: true, production: true, omit: ['dev', 'a'] }, {}, 'alias')
  await run(['omit'], { dev: true, include: [] }, {}, 'frozen', true)
  await run(['omit'], { optional: false, omit: 'text' }, {}, '', true)
  await run(['omit'], { dev: true, include: 'text' }, {}, '', true)
  const settings = [
    ['global', 'location', 'global-style', 'legacy-bundling'],
    ['save-bundle', 'save-peer', 'save-exact', 'save-prefix'],
    ['ignore-scripts', 'package-lock', 'package-lock-only', 'otp'],
  ]
  for (const keys of settings) {
    for (let i = 0; i < 16; i++) {
      const obj = flags(keys, i)
      const extra = i % 2 ? { location: 'global', 'save-prefix': '~', otp: 'synthetic' } : {}
      await run(keys, { ...obj, ...extra })
      await run([...keys].reverse(), obj, { global: true, saveBundle: true, packageLockOnly: true })
    }
  }
  assert.equal(actions.size, 22)
  assert.deepEqual(actions, new Set(Object.keys(native)))
  for (const value of [true, {}, [null]]) {
    const r = await protect(tag, () => call('config.selection', value))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-selection.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
