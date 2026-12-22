'use strict'

const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve, relative } = require('node:path')
const { readFileSync, appendFileSync } = require('node:fs')
const { runCases } = require('./api-live.cjs')
const { call } = require('../../workspaces/bridge.cjs')
const { Definition, build } = require('../../workspaces/config-definition.cjs')
const catalog = require('../../workspaces/config-catalog.cjs')
const { root } = require('../../workspaces/child.cjs')
const types = require('../../workspaces/config/lib/type-defs.js')
const ci = require('../../workspaces/config-ci.cjs')
const npm = process.argv[2]
const old = createRequire(resolve(npm, 'package.json'))
const orig = old('@npmcli/config/lib/type-defs.js')
const oldCI = old('ci-info')
const tag = '@npmcli/config/lib/definitions/definition.js'
const entry = '@npmcli/config/lib/definitions'
const source = () => {
  delete require.cache[old.resolve(entry)]
  delete require.cache[old.resolve(entry + '/definitions.js')]
  return old(entry)
}
const generate = () => {
  const { rows, ...tables } = catalog()
  return { ...tables, definitions: build(rows) }
}

const checkGyp = (base, file) => {
  const path = 'node_modules/node-gyp/bin/node-gyp.js'
  appendFileSync('node-gyp.jsonl', JSON.stringify([base, file]) + '\n')
  assert.equal(relative(base, file), path)
  assert.deepEqual(readFileSync(file), readFileSync(resolve(npm, path)))
  return path
}
const summarize = (C, index) => {
  const native = C === Definition
  const { definitions, defaults, shorthands, nerfDarts, proxyEnv } = native ? generate() : source()
  const base = native ? root : npm
  assert.equal(Object.keys(definitions).length, 191)
  assert.deepEqual(Object.keys(defaults), Object.keys(definitions))
  const path = checkGyp(base, defaults['node-gyp'])
  for (const [key, def] of Object.entries(definitions)) {
    assert.ok(def instanceof C)
    assert.equal(def.default, defaults[key])
  }
  const values = { ...defaults, 'node-gyp': path }
  if (index > 0) {
    return values
  }
  const byType = new Map(Object.entries(native ? types : orig).map(([k, def]) => [def.type, k]))
  const name = v => Array.isArray(v) ? v.map(name) : byType.has(v) ? { ctor: byType.get(v) } : v
  const flat = new Set(Object.values(definitions).map(d => d.flatten).filter(Boolean))
  if (!native) {
    assert.equal(flat.size, 54)
  }
  const table = Object.entries(definitions).map(([k, d]) => {
    const row = { ...d, type: name(d.type), default: values[k] }
    if (row.flatten && !native) {
      assert.equal(row.flatten.name, 'flatten')
      assert.equal(row.flatten.length, 3)
      row.flatten = d.flatten === definitions._auth.flatten ? 'copy' : 'special'
    }
    return [k, row]
  })
  return { values, shorthands, nerfDarts, proxyEnv, table }
}

const tests = async (compare, protect) => {
  const mappings = [{}, { EDITOR: 'code', VISUAL: 'other', LC_ALL: 'en_US.UTF8', LANG: 'C',
    TERM: 'dumb', NO_COLOR: 'true', SHELL: '/bin/alt', SYSTEMROOT: 'C:\\windows',
    LOCALAPPDATA: 'D:\\user', ComSpec: 'cmd-p', NODE_ENV: 'production' },
  { EDITOR: '', VISUAL: 'v', LANG: 'utf-8', LC_CTYPE: 'bad', NODE_ENV: 'Production', NO_COLOR: '0' },
  { LC_CTYPE: 'utf-8', EDITOR: 'edit', NODE_ENV: 'production', SHELL: '', NO_COLOR: '' },
  { LANG: 'zh_CN.uTf8', SYSTEMROOT: 'X:\\sys', ComSpec: '', TERM: 'screen' },
  { LC_ALL: 'C', LC_CTYPE: 'en.UTF8', LANG: 'utf8', LOCALAPPDATA: '', VISUAL: '', NO_COLOR: '1' }]
  const props = [[process, 'env'], [process, 'platform'], [process.stdout, 'isTTY'], [process.stderr, 'isTTY']]
  const restore = props.map(([obj, key]) => Object.getOwnPropertyDescriptor(obj, key))
  const status = [ci.isCI, oldCI.isCI]
  const set = (i, value) => Object.defineProperty(props[i][0], props[i][1], { value, configurable: true })
  let i = 0
  try {
    for (const env of mappings) {
      set(0, { ...env })
      for (let bits = 0; bits < 16; bits++) {
        set(1, bits & 1 ? 'win32' : 'linux')
        set(2, !!(bits & 2))
        set(3, !!(bits & 4))
        ci.isCI = oldCI.isCI = !!(bits & 8)
        const r = await compare(tag, C => summarize(C, i))
        assert.equal(r.state.error, undefined)
        i++
      }
    }
  } finally {
    ;[ci.isCI, oldCI.isCI] = status
    props.forEach(([obj, key], j) => {
      if (restore[j]) {
        Object.defineProperty(obj, key, restore[j])
      } else {
        delete obj[key]
      }
    })
  }
  for (const request of [[], [false, false, true, false, '', { UNKNOWN: 'no' }],
    [false, false, true, true, '', { EDITOR: 1 }]]) {
    const r = await protect(tag, () => call('config.catalog', request))
    assert.equal(r.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

runCases('config-catalog.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
