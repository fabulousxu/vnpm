'use strict'

const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const api = require('../../workspaces/arb-script-identity.cjs')

const inspect = (mask, resolved) => (impl, events) => {
  const proxy = (label, object) => new Proxy(object, {
    get (target, key) {
      events.push(label + '.' + String(key))
      return target[key]
    },
  })
  const name = mask & 1 ? 'alias' : 'x'
  const spec = mask & 1 ? 'npm:real@1' : '^2.0.0'
  const first = proxy('link1', {
    resolved: mask & 2 ? 'file:input' : null,
    isRegistryDependency: !!(mask & 4),
    edgesIn: new Set([{ name, spec }]),
  })
  const next = proxy('link2', {
    resolved: mask & 8 ? 'file:input' : '/p/actual',
    isRegistryDependency: !!(mask & 16),
    edgesIn: new Set([{ name: mask & 32 ? 'other' : name, spec: mask & 32 ? '*' : spec }]),
  })
  const edges = [undefined, new Set(), new Set([{ name, spec }]),
    new Set([{ name: 'invalid name', spec: '*' }, { name: 'local', spec: 'file:local' }])]
  const paths = ['/p/x', '/p/node_modules/.store/x', '/p/node_modules/.store', '/p/node_modules/.store2/x']
  const node = proxy('node', {
    name: 'display', version: '1.2.3', resolved, root: proxy('root', { path: '/p', realpath: '/other' }),
    isInStore: !!(mask & 64), path: paths[(mask >> 7) & 3],
    realpath: mask & 8 ? '/other/node_modules/.store/y' : '/p/actual',
    edgesIn: edges[(mask >> 9) & 3], linksIn: new Set([first, next]),
  })
  return [impl.getTrustedRegistryIdentity(node), impl.trustedDisplay(node), impl.resolvedSourceSpecs(node)]
}

const registry = (mask, resolved) => impl => {
  const first = { isRegistryDependency: !!(mask & 1) }
  const second = { isRegistryDependency: !!(mask & 2) }
  const node = {
    isRegistryDependency: [true, false, undefined, null][(mask >> 2) & 3],
    isInStore: !!(mask & 16), version: mask & 32 ? '3.0.0' : '',
    resolved, linksIn: new Set(mask & 64 ? [first, second] : []),
    edgesIn: new Set(mask & 128 ? [{ name: 'x', spec: '*' }] : []),
  }
  // The public reference exposes registry classification through matches.
  // Supply an unambiguous x identity, including for the linked candidate.
  first.edgesIn = second.edgesIn = new Set([{ name: 'x', spec: '*' }])
  if (impl !== api) {
    return impl.matches(node, 'x', false)
  }
  return impl.isRegistryNode(node) && impl.getTrustedRegistryIdentity(node)?.name === 'x'
}

const tests = async (compare, protect) => {
  for (const resolved of [undefined, 'file:input', 'https://host/x/-/x-2.3.4.tgz']) {
    for (let mask = 0; mask < 2048; mask++) {
      const row = await compare(inspect(mask, resolved))
      assert.equal(row.state.error, undefined)
    }
  }
  for (const url of ['', 'file:x', 'https://host/x/-/x-2.3.4.tgz', 'https://other/p/-/unusual-1',
    'https://host//-/x-2.0.0.tgz', 'http://host/a/p/-/x-2.tar', 'https://h/x/-/a-4']) {
    for (let mask = 0; mask < 256; mask++) {
      await compare(registry(mask, url))
    }
  }
  const values = ['', ' ', '1.0.0', 'v2.0.0', '1.0.0-beta.1', '1.2.3+build', '01.0.0', '1.2',
    '*', 'latest', '>=1.2.3', '=1.2.3', '3.2.1 || 3.4.5', '1.2.3 ||', '文']
  for (const left of values) {
    for (const right of values) {
      await compare(impl => impl.isExactVersionDisjunction(left + ' || ' + right))
    }
  }
  for (const value of [false, 1, {}, null, undefined, [], '2.0.0']) {
    await compare(impl => impl.isExactVersionDisjunction(value))
  }
  for (const input of [[], {}, 1, false, ['store', [0], []], ['store', [], [null]], ['archive', null]]) {
    const { state } = await protect(() => call('arb.scriptIdentity', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-script-identity', 'script-allowed', api, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
