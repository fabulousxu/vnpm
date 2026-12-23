'use strict'

// workspaces/arborist/test/shrinkwrap.js: filling missing node metadata
// from yarn.lock must not replace a conflicting installed value.
const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const Native = require('../../workspaces/arborist/lib/shrinkwrap.js')

const trace = (label, obj, events, stop) => new Proxy(obj, {
  get (target, key) {
    const field = label + '.' + String(key)
    events.push(['get', field])
    if (field === stop) {
      throw new Error('read ' + field)
    }
    return target[key]
  },
  set (target, key, value) {
    const field = label + '.' + String(key)
    events.push(['set', field, value])
    if (field === stop + '=') {
      throw new Error('write ' + field)
    }
    target[key] = value
    return true
  },
})

const yarn = 'https://registry.yarnpkg.com/x/-/x-1.0.0.tgz'
const runEdge = (state, input, hint, spec, stop) => (C, events) => {
  const lock = new C({ path: resolve('project') })
  lock.reset()
  const path = resolve(lock.path, 'node_modules/x')
  const row = { path, realpath: path, name: 'x', packageName: 'x', package: { version: '1.0.0' }, ...input }
  const node = trace('node', row, events, stop)
  const edge = trace('edge', { valid: state !== 'invalid', spec, to: state === 'dangling' ? null : node },
    events, stop)
  const data = { ...hint }
  const entry = trace('entry', data, events, stop)
  const entries = state === 'none' ? null : trace('table', {
    size: state === 'empty' ? 0 : 1,
    get (key) {
      events.push(['getKey', key])
      return state === 'absent' ? undefined : entry
    },
  }, events, stop)
  if (state !== 'disabled') {
    lock.yarnLock = trace('lock', { entries }, events, stop)
  }
  try {
    const result = lock.addEdge(edge)
    const keys = Object.keys(lock.data.packages)
    row.package.deprecated = 'pending'
    const meta = lock.get(path)
    return [result, keys, meta, meta === lock.get(path), row, data, lock.tree]
  } finally {
    events.push([row.resolved, row.integrity, data.resolved, data.integrity])
  }
}

const tests = async (compare, protect) => {
  const input = { resolved: null, integrity: null, version: '1.0.0' }
  const hint = { resolved: yarn, integrity: 'one', version: '1.0.0' }
  for (const state of ['disabled', 'invalid', 'dangling', 'none', 'empty', 'absent', 'entry']) {
    for (const stop of ['edge.valid', 'edge.to', 'node.resolved', 'node.integrity', 'lock.entries',
      'table.size', 'node.name', 'edge.spec', 'table.get', 'node.version', 'entry.version',
      'entry.integrity', 'entry.resolved', 'entry.resolved=', 'node.integrity=', 'node.resolved=',
      'node.path', undefined]) {
      await compare(runEdge(state, input, hint, '^1', stop))
    }
  }
  for (const spec of ['^1', 'npm:y@*', 'file:../local']) {
    for (const resolved of [null, undefined, yarn, 'file:../dir', 'https://example.test/x.tgz']) {
      for (const integrity of [undefined, null, 'one', 'two']) {
        for (const version of [undefined, '1.0.0', '2.0.0']) {
          for (const next of [null, '', yarn, 'http://registry.yarnpkg.com/x.tgz',
            'https://registry.npmjs.org/x.tgz', 'file:../dir', 'https://example.test/x.tgz']) {
            for (const digest of [undefined, 'one', 'two']) {
              const record = { resolved: next, integrity: digest, version: '1.0.0' }
              await compare(runEdge('entry', { resolved, integrity, version }, record, spec))
            }
          }
        }
      }
    }
  }
  for (const data of [[], ['file', null], ['default', []], ['normalize', true], ['extra']]) {
    const { state } = await protect(() => call('arb.lockEdge', data))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-lock-edge', 'shrinkwrap', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
