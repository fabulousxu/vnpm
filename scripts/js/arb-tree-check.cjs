'use strict'

// workspaces/arborist/test/tree-check.js. The upstream mock activates
// the same callback as ARBORIST_DEBUG=1. Run in a private child process.
const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
process.env.ARBORIST_DEBUG = '1'
const native = require('../../workspaces/arborist/lib/tree-check.js')
const original = old('@npmcli/arborist/lib/tree-check.js')

const node = name => ({
  location: name, path: '/' + name, realpath: '/' + name, inventory: new Set(),
  children: new Map(), edgesOut: new Map(), fsChildren: new Set(), linksIn: new Set(), tops: new Set(),
})
const issues = ['double root', 'node from other root in tree', 'non-root has non-zero inventory',
  'not in inventory', 'dev edges on non-top node', 'node with same path as root',
  'non-link with mismatched path/realpath', 'unreachable in inventory']
const expected = bits => {
  const checks = [
    bits & 1, bits & 2, bits & 4, (bits & 8) && !(bits & 256), (bits & 16) && !(bits & 512),
    (bits & 32) && !(bits & 1024), (bits & 64) && !(bits & 2048), bits & 128,
  ]
  return issues[checks.findIndex(Boolean)]
}

const sample = (bits, route, fail, trace = false, observeSetup = true) => (check, log) => {
  let armed = observeSetup
  const track = name => trace ? new Proxy(node(name), {
    get (obj, key) {
      log.push([name, key])
      if (armed && log.length === fail) {
        throw Object.assign(new Error('interrupted'), { name, key, fail })
      }
      return obj[key]
    },
  }) : node(name)
  const root = track('root')
  const child = track('child')
  const other = track('other')
  root.isRoot = root.isTop = true
  root.root = root
  root.inventory.add(root)
  root.isLink = !!(bits & 1024)
  child.isRoot = !!(bits & 1)
  child.root = bits & 2 ? other : root
  if (bits & 4) {
    child.inventory.add(root).add(other)
  }
  if (!(bits & 8)) {
    root.inventory.add(child)
  }
  child.edgesOut.set('a', { dev: !!(bits & 16), type: 'dev', name: 'a', spec: '^1', error: 'INVALID' })
  child.edgesOut.set('b', { dev: false })
  if (bits & 32) {
    child.path = root.path
  }
  child.realpath = bits & 64 ? '/different' : child.path
  if (bits & 128) {
    root.inventory.add(other)
  }
  child.dummy = !!(bits & 256)
  child.isTop = !!(bits & 512)
  child.isLink = !!(bits & 2048)
  child.parent = root
  child.target = child
  child.tops.add(root)
  if (route === 'children') {
    root.children.set('kid', child)
  } else if (['parent', 'fsParent', 'target'].includes(route)) {
    root[route] = child
  } else {
    root[route].add(child)
  }
  root.linksIn.add({ then: true, location: 'pending' })
  root.tops.add(root)
  if (trace) {
    log.length = 0
  }
  armed = true
  return check(root) === root
}

const cyclic = (mask, validate) => check => {
  const members = ['a', 'b', 'c'].map(node)
  const root = members[0]
  root.isRoot = true
  for (const [i, n] of members.entries()) {
    root.inventory.add(n)
    n.root = root
    for (const [j, child] of members.entries()) {
      if (mask & (1 << (3 * i + j))) {
        n.children.set(child.location, child)
      }
    }
  }
  return check(root, validate) === root
}

const tests = async (compare, protect) => {
  for (let bits = 0; bits < 4096; bits++) {
    const { state } = await compare(sample(bits, 'children'))
    assert.equal(state.error?.message, expected(bits))
    if (!state.error) {
      assert.deepEqual(state.value, ['boolean', true])
    }
  }
  for (const route of ['parent', 'fsParent', 'target', 'children', 'fsChildren', 'linksIn', 'tops']) {
    for (const bits of [0, 1, 2, 4, 8, 16, 32, 64, 128]) {
      await compare(sample(bits, route, undefined, true))
    }
  }
  const seen = await compare(sample(128, 'children', undefined, true))
  for (let index = 1; index <= seen.effects.length; index++) {
    const { state } = await compare(sample(128, 'children', index, true))
    assert.equal(state.error.message, 'interrupted')
    const interrupted = await compare(sample(128, 'children', index, true, false))
    assert.equal(interrupted.state.error.message, 'interrupted')
    assert.deepEqual(interrupted.effects, seen.effects.slice(0, index))
  }
  for (let mask = 0; mask < 512; mask++) {
    const reachable = new Set([0])
    for (const a of reachable) {
      for (let b = 0; b < 3; b++) {
        if (mask & (1 << (3 * a + b))) {
          reachable.add(b)
        }
      }
    }
    for (const validate of [false, true]) {
      const { state } = await compare(cyclic(mask, validate))
      assert.equal(state.error?.message, validate && reachable.size < 3 ? issues[7] : undefined)
    }
  }
  for (const item of [{}, { root: {} }, null, undefined]) {
    await compare(check => check(item) === item)
  }
  for (const args of [{}, false, [], 'rules']) {
    const { state } = await protect(() => call('arb.treeCheck', args))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-tree-check', 'tree-check', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
