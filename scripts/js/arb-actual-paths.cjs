'use strict'

const assert = require('node:assert/strict')
const { dirname, relative, resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { write } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const native = require('../../workspaces/arb-actual-paths.cjs')
const { readdirScoped } = old('@npmcli/fs')
const { commonAncestorPath } = old('common-ancestor-path')
const { walkUp } = old('walk-up-path')
const original = {
  async names (dir, direct) {
    const all = (await readdirScoped(dir)).map(p => p.replace(/\\/g, '/'))
    return direct ? all.filter(p => !/^(@[^/]+\/)?\./.test(p)) : all
  },
  parents (path, root) {
    const stop = root && commonAncestorPath(path, root)
    const out = []
    for (const p of walkUp(dirname(path))) {
      if (stop && /^\.\.(?:[\\/]|$)/.test(relative(stop, p))) {
        break
      }
      out.push(p)
    }
    return out
  },
}
const tests = async (compare, protect) => {
  const parts = ['x', 'X', '中文', '@scope', '..folder', 'x y', '.cache', '..\\name', 'node_modules']
  const paths = ['/']
  for (const top of parts) {
    paths.push('/' + top)
    for (const name of parts) {
      paths.push(resolve('/', top, name, 'child'))
    }
  }
  for (const path of paths) {
    await compare(api => api.parents(path))
    for (const root of paths) {
      await compare(api => api.parents(path, root))
    }
  }
  const sets = [
    {}, { a: {}, b: {}, '.retired': {} }, { '@': { x: {}, '.hidden': {} } },
    { '@a': { '.hidden': {}, normal: {}, 'a\\b': {} }, '@b': { c: {} } },
    { '@a': 'file' }, { '@scope': ['nowhere'] }, { '@s': ['dir'], dir: { hello: {} } },
    { '.': {}, 'plain\\folder': {}, 'x\\.dot': {}, '@s\\.retired': {} },
  ]
  for (const [i, entries] of sets.entries()) {
    const dir = write(resolve('modules' + i), entries)
    for (const direct of [false, true]) {
      await compare(api => api.names(dir, direct))
    }
  }
  await compare(api => api.names(resolve('missing'), true))
  for (const input of [false, {}, ['parents', []], ['parents', 1, '/'], ['parents', '/', null],
    ['names', 1, []], ['names', true, [null]], ['names', false, {}]]) {
    const { state } = await protect(() => call('arb.actualPaths', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-actual-paths', 'actual-paths', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
