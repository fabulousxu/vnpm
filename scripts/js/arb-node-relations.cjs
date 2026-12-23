'use strict'

// test/node.js, matches, satisfies, canReplace and canDedupe.
// Proxies record short-circuiting and repeated property reads.
const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Source = require('./arb-node-source.cjs')
const Native = require('../../workspaces/arb-node-relations.cjs')(Source)
const Edge = require('../../workspaces/arborist/lib/edge.js')
const OriginalEdge = old('@npmcli/arborist/lib/edge.js')
const node = (C, fields) => Object.create(C.prototype, Object.fromEntries(
  Object.entries({ name: 'x', packageName: 'x', version: '1.2.3', path: '/p',
    root: { realpath: '/p' }, parent: {}, edgesOut: new Map(), edgesIn: new Set(),
    isTop: false, isLink: false, isProjectRoot: false, ...fields })
    .map(([key, value]) => [key, { value, writable: true, configurable: true }])))
const trace = (target, effects, id) => new Proxy(target, {
  get (obj, k, receiver) {
    effects.push(id + '.' + String(k))
    return Reflect.get(obj, k, receiver)
  },
})
const content = m => (C, effects) => {
  const a = trace(node(C, {
    isLink: m & 1, isProjectRoot: m & 4, integrity: m & 16 ? 'a' : '', resolved: m & 64 ? 'p' : '',
    packageName: m & 256 ? 'x' : null, version: m & 1024 ? '1' : undefined,
    target: { matches: other => { effects.push(['target', other]); return other } },
  }), effects, 'a')
  const b = trace(node(C, {
    isLink: m & 2 ? true : undefined, isProjectRoot: m & 8, integrity: m & 32 ? 'b' : '',
    resolved: m & 128 ? 'p' : null, packageName: m & 512 ? 'x' : '', version: m & 2048 ? '2' : null,
    target: 'link',
  }), effects, 'b')
  return [a.matches(a), a.matches(b), b.matches(node(C, { name: 'y' }))]
}
const replace = m => (C, effects) => {
  const scope = { isEqual (x) { effects.push(['rule', x === scope]); return !!(m & 8) } }
  const x = node(C, { overrides: m & 1 ? scope : null, isTop: m & 32 })
  const y = node(C, { overrides: m & 2 ? scope : null })
  const dep = node(C, { parent: m & 16 ? x.parent : null })
  const child = { from: x, to: dep, valid: !!(m & 64) }
  if (m & 4) {
    x.edgesOut.set('child', child)
    dep.edgesIn.add(child)
  }
  if (m & 128) {
    dep.edgesIn.add({ to: dep, from: node(C), valid: true })
  }
  const edge = trace({
    from: dep, to: x, peer: m & 256, valid: true,
    satisfiedBy (other) { effects.push(['satisfy', other === y]); return m & 512 },
  }, effects, 'edge')
  x.edgesIn.add(edge)
  dep.edgesOut.set('x', edge)
  const ignored = m & 1024 ? ['x'] : []
  return [x.canReplaceWith(y, ignored), y.canReplace(x, ignored)]
}
const dedupe = (m, v, w) => (C, effects) => {
  const other = trace({
    version: v, matches: n => { effects.push(['matches', n === x]); return m & 32 },
    canReplace: n => { effects.push(['replace', n === x]); return m & 64 },
  }, effects, 'other')
  const grand = { resolve (name) { effects.push(['resolve', name]); return m & 16 ? other : null } }
  const parent = trace({ resolveParent: m & 4 ? grand : null }, effects, 'parent')
  const x = trace(node(C, {
    inDepBundle: m & 1, resolveParent: m & 2 ? parent : null, version: w, overridden: m & 128,
    edgesIn: m & 8 ? new Set([1]) : new Set(),
  }), effects, 'x')
  return x.canDedupe(m & 256, m & 512)
}
const tests = async (compare, protect) => {
  for (let i = 0; i < 4096; i++) {
    await compare(content(i))
  }
  for (let i = 0; i < 2048; i++) {
    await compare(replace(i))
  }
  for (let i = 0; i < 1024; i++) {
    await compare(dedupe(i, '2.1.0', '1.2.0'))
  }
  const versions = ['1.2.0', 'v1.2.0', '1.2.0+2', '2.0.0-3', '2.0.0-10', '0.0.1',
    'bad', '1.0', '1'.repeat(257), '9007199254740992.1.0', '01.2.0', null, 3, {}, undefined]
  for (const a of versions) {
    for (const b of versions) {
      for (let flags = 0; flags < 8; flags++) {
        await compare(dedupe(94 | (flags << 7), a, b))
      }
    }
  }
  for (const spec of ['x', 'y@1', 'x@latest', '^1.2.0', '<1', '*', 'x@1', 'x@1.2', 'file:../p',
    'x@file:../p', 'y@foo bar', 'x@foo bar', 'x@npm:y@^1', undefined, null, 3, { raw: 'x@1' }]) {
    for (const version of ['1.2.3', '1.2.3-beta.1', '2.0.0', '']) {
      await compare(C => node(C, { version, package: { name: 'x', version } }).satisfies(spec))
    }
  }
  for (const name of ['x', 'y']) {
    for (const spec of ['*', '1', '2', '1.2.3', 'latest', 'file:./dir']) {
      await compare(C => {
        const E = C === Native ? Edge : OriginalEdge
        const edge = new E({ name, type: 'prod', spec, from: new Source({ path: '/p' }) })
        return node(C, { package: { name: 'x', version: '1.2.3' } }).satisfies(edge)
      })
    }
  }
  for (const data of [false, '', {}, [], ['eq'], ['gt', '', '', '', 4]]) {
    const { state } = await protect(() => call('arb.nodeRelations', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-node-relations', 'node', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
