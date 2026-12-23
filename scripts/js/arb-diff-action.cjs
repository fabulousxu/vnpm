'use strict'

// The direct constructor in lib/diff.js computes action before parent,
// leaves, unchanged and removed. Observe loads and errors in that order.
const assert = require('node:assert/strict')
const { writeFileSync } = require('node:fs')
const { call } = require('../../workspaces/arb-client.cjs')
const { run } = require('./arb-live.cjs')
const { initialize } = require('../../workspaces/arb-diff-action.cjs')
class Diff {
  constructor (args) { initialize(this, args) }
}

const trial = (old, next, fail) => (Ctor, effects) => {
  const wrap = (label, value) => value && new Proxy(value, {
    get (obj, key) {
      const item = label + '.' + String(key)
      effects.push(item)
      if (item === fail) {
        throw new Error('test getter ' + item)
      }
      return obj[key]
    },
  })
  const actual = wrap('a', old)
  const ideal = wrap('i', next)
  const filterSet = new Set()
  const omit = new Set(['dev'])
  const d = new Ctor({ actual, ideal, filterSet, omit })
  return [Object.keys(d), d.action, d.actual === actual, d.ideal === ideal, d.filterSet === filterSet,
    d.omit === omit, d.resolved, d.integrity, d.parent, d.children, d.leaves, d.unchanged, d.removed,
    new Set([d.children, d.leaves, d.unchanged, d.removed]).size]
}

const tests = async (compare, protect) => {
  writeFileSync('bin', 'sample')
  const hashes = [undefined, null, '', 'sha512-abc', 'sha512-xyz', 'sha256-xyz',
    'sha256-xyz sha512-abc', 'invalid', false, {}]
  const resolved = [undefined, null, '', 'left', 'right']
  const bins = [[], ['bin'], ['bin', 'absent'], ['absent', 'bin'], undefined]
  const root = { isRoot: true }
  const base = { version: '1.0.0', binPaths: ['bin'], isRoot: false }
  const full = { ...base, integrity: 'sha512-abc', resolved: 'same' }
  const alt = { ...base, version: '2.0.0' }
  const objects = [undefined, null, root, base, alt, full, { inDepBundle: true }, { ...base, patchRemoved: true },
    { ...base, patched: {} }, { ...base, patched: { integrity: 'one' } }, { ...base, patched: { integrity: 'two' } }]
  for (const a of objects) {
    for (const b of objects) {
      await compare(trial(a, b))
      for (const side of ['a', 'i']) {
        for (const key of ['inDepBundle', 'isRoot', 'version', 'integrity', 'resolved', 'patched',
          'patchRemoved', 'binPaths']) {
          await compare(trial(a, b, side + '.' + key))
        }
      }
    }
  }
  for (const left of hashes) {
    for (const right of hashes) {
      for (const a of resolved) {
        for (const b of resolved) {
          for (const binPaths of bins) {
            await compare(trial({ ...base, integrity: left, resolved: a },
              { ...base, integrity: right, resolved: b, binPaths }))
          }
        }
      }
    }
  }
  for (const value of [[], {}, 1, ['early'], true]) {
    const { state } = await protect(() => call('arb.diffAction', value))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-diff-action', 'diff', Diff, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
