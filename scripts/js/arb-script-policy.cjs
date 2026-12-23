'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arborist/lib/script-allowed.js')

const keys = ['x', 'x@*', 'x@1.2.3', 'x@2.3.4', 'x@1.2.3 || 2.3.4', 'x@latest', 'x@^1', 'x@1.x',
  'x@1 || 2', 'x@1.2.3-beta.1', 'x@v1.2.3', 'x@1.2.3+build', 'alias', 'alias@npm:x@*', 'y', 'bad name']
const sources = [null, 'https://example.test/x/-/x-1.2.3.tgz', 'https://example.test/x/-/x-2.3.4.tgz',
  'https://example.test/x/-/x-1.2.3-beta.1.tgz', 'https://example.test/y/-/y-1.2.3.tgz', 'file:../p']

const check = (mask, resolved, key) => (impl, events) => {
  const observe = (label, obj) => new Proxy(obj, {
    get (target, key) {
      events.push([label, String(key)])
      return target[key]
    },
  })
  const node = observe('node', {
    root: observe('root', { path: '/p' }), name: 'local', version: '1.2.3', resolved,
    inBundle: !!(mask & 1), isRegistryDependency: [undefined, false, true, null][(mask >> 1) & 3],
    edgesIn: new Set(mask & 8 ? [{ name: 'alias', spec: 'npm:x@*' }] : []),
  })
  const policy = Object.fromEntries([[key, false], ['x', true], ['x@1.2.3', false], ['y', 'ignored']])
  return [impl.matches(node, key), impl.matches(node, key, false), impl.matches(node, key, true),
    impl(node, observe('policy', policy)), impl.isScriptAllowed(node, { [key]: true }),
    impl(node, { [key]: false }), impl.getPolicySourceKey(node)]
}

const files = ['file:./src', 'file:src', '/p/src', 'file:/p/src', 'file:../src', 'file:src.tgz',
  'https://example.test/src.tgz', 'https://example.test/src.tgz#one', 'https://example.test/src.tgz?v=1']
const source = (mask, resolved, key) => impl => {
  const node = {
    root: mask & 1 ? { path: '/p' } : undefined, path: '/p/folder', realpath: mask & 2 ? '/p/src' : '/src',
    resolved: mask & 4 ? resolved : null,
    linksIn: new Set(mask & 8 ? [{ resolved }, { resolved: 'file:./other' }] : []),
    isInStore: !!(mask & 16),
  }
  return [impl(node, { [key]: true }), impl(node, { [key]: false }), impl.getPolicySourceKey(node),
    impl.matchFileOrDir(node, { saveSpec: key, fetchSpec: '/p/src' })]
}

const tests = async (compare, protect) => {
  for (const resolved of sources) {
    for (const key of keys) {
      for (let mask = 0; mask < 16; ++mask) {
        const { state } = await compare(check(mask, resolved, key))
        assert.equal(state.error, undefined)
      }
    }
  }
  for (const resolved of files) {
    for (const key of files) {
      for (let mask = 0; mask < 32; ++mask) {
        const { state } = await compare(source(mask, resolved, key))
        assert.equal(state.error, undefined)
      }
    }
  }
  for (const resolved of sources) {
    const node = { root: { path: '/p' }, resolved, edgesIn: new Set([{ name: 'x', spec: '*' }]),
      isRegistryDependency: true }
    for (const policy of [undefined, null, true, false, 0, 'x', [], {}, { x: null }, { x: 1 }]) {
      await compare(impl => impl(node, policy))
    }
    for (const a of keys) {
      for (const b of keys) {
        await compare(impl => [impl(node, { [a]: true, [b]: false }), impl(node, { [b]: false, [a]: true })])
      }
    }
  }
  for (const input of [[], {}, false, ['registry', 'x', {}], ['verdict'], ['verdict', [true, null]],
    ['verdict', ['false']], ['safe', '/p', '/p', 1], ['suggest', false, []], ['suggest', null, [{}]]]) {
    const { state } = await protect(() => call('arb.scriptPolicy', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-script-policy', 'script-allowed', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
