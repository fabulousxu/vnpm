'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arborist/lib/unreviewed-scripts.js')

const walk = (mask, flags, policy) => async (impl, events) => {
  const observe = (id, value) => new Proxy(value, {
    get (target, key) {
      events.push(id + '.' + String(key))
      return target[key]
    },
  })
  const scripts = Object.freeze(mask & 1024 ? {} : { preinstall: 'one', install: 'two', postinstall: '三' })
  const node = observe('node', {
    name: 'x', isProjectRoot: !!(mask & 1), isWorkspace: !!(mask & 2), isLink: !!(mask & 4),
    inBundle: !!(mask & 8), inert: !!(mask & 16), extraneous: !!(mask & 32), parent: mask & 64 ? {} : null,
    linksIn: [undefined, new Set(), new Set([{}]), null][(mask >> 7) & 3], isRegistryDependency: true,
    package: Object.freeze({ scripts, gypfile: false }), hasInstallScript: !!(mask & 2048),
    resolved: 'https://example.test/x/-/x-1.0.0.tgz', root: { path: '/p' },
  })
  const other = observe('next', { name: 'y', package: { scripts: { install: 'last' } } })
  const nodes = [node, other, node]
  const tree = observe('tree', { inventory: new Map(nodes.entries()) })
  const rows = await impl.collectUnreviewedScripts({
    tree, policy, skipExtraneous: !!(mask & 512), ignoreScripts: !!(flags & 1),
    includeWhenIgnored: !!(flags & 2), dangerouslyAllowAllScripts: !!(flags & 4),
  })
  return rows.map(row => {
    const id = nodes.indexOf(row.node)
    assert.notEqual(id, -1)
    assert.notEqual(row.scripts, scripts)
    return [Object.keys(row), id, row.scripts]
  })
}

const report = (mask, remediation) => (impl, events) => {
  const value = (label, text) => ({ toString () { events.push(label); return text } })
  const node = {
    get package () {
      events.push('package')
      return mask & 1 ? {
        name: mask & 2 ? value('name', '依赖') : '',
        version: mask & 4 ? value('version', mask & 8 ? '2.0.0' : '') : '',
      } : null
    },
    get name () { events.push('fallback'); return mask & 16 ? 'x' : undefined },
  }
  const scripts = mask & 32 ? {} : { prepare: value('prepare', 'a\nb'), install: value('install', '版本') }
  const entries = mask & 64 ? [] : [{ node, scripts }, { node, scripts: { '1': 0, postinstall: null } }]
  if (mask & 128) {
    entries.length++
  }
  const rows = new Proxy(entries, {
    get (target, key) { events.push('entries.' + String(key)); return target[key] },
  })
  const err = impl.strictAllowScriptsError(rows, { remediation })
  return [err instanceof Error, err.name, err.message, err, Object.getOwnPropertyDescriptor(err, 'code')]
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 4096; ++mask) {
    const { state } = await compare(walk(mask, 0, null))
    assert.equal(state.error, undefined)
  }
  for (const policy of [null, { x: true }, { 'x@1.0.0': false }, { 'x@2.0.0': true }]) {
    for (let flags = 0; flags < 8; ++flags) {
      for (let i = 0; i < 32; ++i) {
        await compare(walk((i << 5) | 1024 | (i & 1 ? 2048 : 0), flags, policy))
      }
    }
  }
  for (const remediation of [undefined, '', 'review\nnext', null, 1]) {
    for (let mask = 0; mask < 256; ++mask) {
      const { state } = await compare(report(mask, remediation))
      assert.equal(state.error, undefined)
    }
  }
  for (const arg of [undefined, null, {}, { tree: {} }, { tree: { inventory: new Set([null]) } },
    { tree: { get inventory () { throw new RangeError('read') } } }]) {
    await compare(impl => impl.collectUnreviewedScripts(arg))
  }
  for (const rows of [null, [{}], [{ scripts: {} }], [{ node: {}, scripts: { prepare: Symbol('s') } }]]) {
    await compare(impl => impl.strictAllowScriptsError(rows))
  }
  for (const input of [[], {}, 0, ['', null, ''], ['0', [], 1], ['1', [false], ''],
    ['1', [['x', '', [null]]], ''], ['1', [['x', '', [['a', true]]]], '']]) {
    const { state } = await protect(() => call('arb.review', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-review', 'unreviewed-scripts', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
