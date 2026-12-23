'use strict'

// Observe build-ideal-tree's userRequests phase with an existing in-memory
// report. No report transport, registry or installer participates.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const { files, write } = require('./arb-tree.cjs')
const native = require('../../workspaces/arb-ideal-report.cjs')
const original = old('@npmcli/arborist')
const resolved = Symbol.for('resolvedAdd')
const root = { name: 'fixture', version: '1.0.0' }
const path = write(resolve('project'), {
  'package.json': JSON.stringify(root),
  'package-lock.json': JSON.stringify({ ...root, lockfileVersion: 3, packages: { '': root } }),
})

const sample = (mask, invalid = false) => async (api, effects) => {
  const before = files(path)
  const arb = new original({ path, offline: true, ignoreExtension: true, force: !!(mask & 1) })
  const done = new Error('end of request handling')
  const ready = new Error('begin report')
  const node = (id, project, workspace) => {
    const pkg = { name: 'item' + id }
    return {
      id, target: { path }, name: pkg.name, version: '1.0.0', location: 'local/' + id,
      get isProjectRoot () { effects.push(['project', id]); return project },
      get isWorkspace () { effects.push(['workspace', id]); return workspace },
      get package () { effects.push(['read', id]); return pkg },
      set package (value) {
        assert.equal(value, pkg)
        effects.push(['refresh', id, structuredClone(value)])
      },
    }
  }
  const owners = [node(1, true, false), node(2, false, true), node(3, false, false)]
  const enqueued = []
  const item = (id, bundled) => ({
    name: 'p' + id, version: '1.0.0', location: 'installed/' + id,
    getBundler () { effects.push(['bundler', id]); return bundled ? owners[1] : null },
    get edgesIn () {
      assert(!bundled)
      const from = id === 1 ? owners : owners.slice(1)
      enqueued.push(...from)
      return from.map(from => ({ from }))
    },
  })
  const entry = {
    name: 'p', nodes: [item(1, !!(mask & 2)), item(2, !!(mask & 4))],
    fixBlockedByReleaseAge: mask & 8 && { version: '1.2.0', before: invalid ? 'bad' : '2024-02-29T02:00:00+07:00' },
  }
  const report = new Map([['p', entry]])
  report.topVulns = new Map()
  if (mask & 16) {
    const fixAvailable = mask & 32 ? { name: 'r', version: '2.0.0', isSemVerMajor: !!(mask & 64) } : false
    report.topVulns.set('p', { topNodes: owners, simpleRange: '^1', fixAvailable })
    if (mask & 128) {
      report.topVulns.set('q', { topNodes: owners.slice(0, 2), simpleRange: '1.x',
        fixAvailable: { name: 'q', version: '1.1.0' } })
    }
  }
  const clock = (event, key) => {
    if (key === 'idealTree:userRequests') {
      if (event === 'end') {
        throw done
      }
      arb.auditReport = report
      arb.addTracker = (...args) => effects.push(['tracker', ...args])
      if (api === native) {
        throw ready
      }
    }
  }
  process.on('time', clock)
  try {
    try {
      await arb.buildIdealTree()
      assert.fail('missing report phase')
    } catch (e) {
      if (e === ready) {
        const depsQueue = []
        assert(api.active(arb))
        await api.queue(arb, { depsQueue }, {})
        assert.equal(depsQueue.length, enqueued.length)
        for (const [i, from] of depsQueue.entries()) {
          assert.equal(from, enqueued[i])
        }
      } else if (e !== done) {
        throw e
      }
    }
    return [owners.map(x => x.package), arb[resolved].map(s => [s.name, s.rawSpec, owners.indexOf(s.tree)])]
  } finally {
    process.off('time', clock)
    assert.deepEqual(files(path), before)
  }
}

const tests = async (compare, protect) => {
  for (let i = 0; i < 256; i++) {
    const { state } = await compare(sample(i))
    assert(state.value)
  }
  for (const mask of [8, 255]) {
    const { state } = await compare(sample(mask, true))
    assert.equal(state.error.name, 'RangeError')
  }
  for (const arg of [false, [], {}, ['age'], ['bundle', 'dir'], ['manual'], ['update', 'n', 'v', 1]]) {
    const { state } = await protect(() => call('arb.idealReport', arg))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-ideal-report', 'ideal-report', native, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
