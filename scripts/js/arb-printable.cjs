'use strict'

// workspaces/arborist/test/printable.js, plus live edge mutation,
// repeated object references and collection ordering.
const assert = require('node:assert/strict')
const { inspect } = require('node:util')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const native = require('../../workspaces/arborist/lib/printable.js')
const tree = (location, opts = {}) => ({
  name: location, location, path: '/app/' + location, realpath: '/app/' + location,
  children: new Map(), fsChildren: new Set(), edgesIn: new Set(), edgesOut: new Map(), ...opts,
})
const view = obj => {
  if (obj instanceof Set) {
    return ['Set', [...obj].map(view)]
  }
  if (obj instanceof Map) {
    return ['Map', [...obj].map(([k, v]) => [k, view(v)])]
  }
  if (obj && typeof obj === 'object') {
    return [obj.constructor.name, Object.entries(obj).map(([k, v]) => [k, view(v)])]
  }
  return obj
}

const sample = (mask, fail) => (print, effects) => {
  const values = {
    packageName: mask & 1 ? 'a' : 'b', version: mask & 2 ? '1.0.0' : '',
    resolved: mask & 4 ? null : undefined, extraneous: mask & 8, dev: mask & 16,
    optional: mask & 32, devOptional: mask & 64, peer: mask & 128, inBundle: mask & 256,
    inDepBundle: mask & 256, getBundler: () => ({ location: 'owner' }),
    isWorkspace: mask & 512, isProjectRoot: mask & 1024, package: { bundleDependencies: ['a'] },
  }
  const source = new Proxy(tree('a', values), {
    get (obj, key) {
      effects.push(key)
      if (effects.length === fail) {
        throw new Error('stop at ' + key)
      }
      return obj[key]
    },
  })
  const path = []
  const result = print(source, path)
  assert.deepStrictEqual(path, [source])
  assert.equal(result.bundleDependencies, values.package.bundleDependencies)
  assert.equal(!!result.devOptional, !!(mask & 64) && !(mask & 48))
  return view(result)
}

const sharing = (mask, visited) => print => {
  const base = tree('root', {
    overrides: { ruleset: new Map([['p', { key: 'p@1', value: '3' }]]) },
    errors: [{ code: 'A' }, { code: 'B', path: '/b', other: 'unused' }],
    error: { code: 'F', path: '', hidden: true },
    workspaces: new Map([['a', '/app/root/b'], ['b', '/app/outside']]),
  })
  base.root = base
  const nodes = [base, ...['É', 'z', 'a', 'Z', 'A', 'ä', 'Ω'].map(k => tree(k))]
  const seen = nodes.slice(0, visited)
  for (const [i, dep] of nodes.slice(1).entries()) {
    const ref = nodes[(i + 3) % nodes.length]
    if (mask & 1) {
      dep.isLink = true
      dep.target = mask & 2 ? ref : null
    }
    if (mask & 4) {
      dep.sourceReference = ref
    }
    if (mask & 8) {
      dep.children.set('origin', base)
    }
    if (mask & 16) {
      base.fsChildren.add(dep)
    }
    base.children.set(dep.name, dep)
  }
  const out = print(base, seen)
  assert.equal(new Set(seen).size, seen.length)
  return [view(out), seen.map(n => nodes.indexOf(n)), inspect(out, { depth: Infinity })]
}

const display = (mask, value) => print => {
  const root = tree('a')
  const e = {
    name: 'dep', type: 'peerOptional', rawSpec: mask & 1 ? '1' : '',
    spec: mask & 2 ? '2' : '', error: mask & 4 ? 'INVALID' : '',
    to: mask & 8 ? { location: 'node_modules/x' } : null,
    from: { location: mask & 16 ? 'b' : '' }, peerConflicted: !!(mask & 32),
  }
  const second = { name: 'other', from: { location: 'a' }, spec: '*', rawSpec: '*' }
  root.edgesIn = new Set([e, second])
  root.edgesOut = new Map([['other', second], ['x', e]])
  const out = print(root)
  const incoming = [...out.edgesIn].find(d => d.name === 'dep')
  const outgoing = out.edgesOut.get('x')
  const observations = [view(out), inspect(out, { depth: Infinity })]
  for (const copy of [incoming, outgoing]) {
    copy.error = copy.override = copy.to = copy.from = value
    observations.push(copy[inspect.custom]())
  }
  return observations
}

const tests = async (compare, protect) => {
  for (const input of [null, false, 0, '', undefined]) {
    await compare(fn => fn(input))
  }
  for (let mask = 0; mask < 2048; mask++) {
    await compare(sample(mask))
  }
  const observed = await compare(sample(2047))
  for (let n = 1; n <= observed.effects.length; n++) {
    const result = await compare(sample(2047, n))
    assert(result.state.error)
  }
  for (let mask = 0; mask < 32; mask++) {
    for (const count of [0, 1, 2]) {
      await compare(sharing(mask, count))
    }
  }
  for (let mask = 0; mask < 64; mask++) {
    for (const value of [null, undefined, false, 1, '', 'x', [], {}, ['a', 'b']]) {
      await compare(display(mask, value))
    }
  }
  for (const payload of [[], false, 'bad', [1, '', '', '', null, null, null, null, false],
    ...[4, 5, 6, 7].map(i => [true, '', '', '', null, null, null, null, false]
      .map((v, j) => i === j ? {} : v))]) {
    const { state } = await protect(() => call('arb.printable', payload))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-printable', 'printable', native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
