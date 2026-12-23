'use strict'

const assert = require('node:assert/strict')
const { run, old } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const report = require('../../workspaces/arborist/lib/audit-report.js')
const reference = old('@npmcli/arborist/lib/audit-report.js')

const trial = (mask, stop) => async (Api, effects) => {
  const provider = Api === original ? reference : report
  const saved = provider.load
  const global = !!(mask & 1)
  const members = !global && mask & 2 ? ['one'] : []
  const lock = !(mask & 4)
  const fix = !!(mask & 8)
  const disabled = !!(mask & 16)
  const onMethod = !!(mask & 32)
  const initial = new Set()
  const flags = { fix, packageLock: lock, workspacesEnabled: !disabled }
  const arb = new Api({ global, offline: true, ignoreScripts: true, workspaces: members,
    includeWorkspaceRoot: !!(mask & 64), filterSet: initial, ...(onMethod ? {} : flags) })
  const arg = { ...flags, workspaces: ['other'], includeWorkspaceRoot: false }
  const prior = { prior: true }
  const answer = {}
  const tree = {}
  const included = new Set([tree])
  const excluded = new Set([answer])
  const error = new Error(stop || 'none')
  const expectedFilter = disabled ? excluded : members.length ? included : initial
  let merged
  const action = name => {
    effects.push(name)
    if (name === stop) {
      throw error
    }
  }
  arb.auditReport = prior
  arb.addTracker = key => {
    assert.equal(key, 'audit')
    action('add')
  }
  arb.finishTracker = key => {
    assert.equal(key, 'audit')
    assert.equal(arb.auditReport, answer)
    action('finish')
  }
  arb.loadVirtual = async (...args) => {
    assert.equal(args.length, 0)
    action('virtual')
    return tree
  }
  arb.loadActual = async options => {
    assert.notEqual(options, arb.options)
    assert.equal(options.filterSet, initial)
    merged = options
    action('actual')
    return {}
  }
  arb.buildIdealTree = async (...args) => {
    assert.equal(args.length, 0)
    action('build')
    arb.idealTree = tree
    return {}
  }
  arb.workspaceDependencySet = (node, names, root) => {
    assert.equal(node, tree)
    assert.equal(names, members)
    assert.equal(root, !!(mask & 64))
    action('include')
    return included
  }
  arb.excludeWorkspacesDependencySet = node => {
    assert.equal(node, tree)
    action('exclude')
    return excluded
  }
  provider.load = async (node, options) => {
    assert.equal(node, tree)
    assert.equal(arb.auditReport, prior)
    assert.equal(options.filterSet, expectedFilter)
    assert.equal(options.workspaces, onMethod ? arg.workspaces : members)
    assert.notEqual(options, arb.options)
    if (!lock) {
      assert.equal(options, merged)
    }
    merged = options
    action('report')
    return answer
  }
  arb.reify = options => {
    assert.equal(options, merged)
    assert.equal(arb.auditReport, answer)
    action('install')
    return Promise.resolve().then(() => {
      action('settled')
      return tree
    })
  }
  const timer = (...args) => effects.push(args)
  process.on('time', timer)
  try {
    const task = onMethod ? arb.audit(arg) : arb.audit()
    assert(task instanceof Promise)
    const value = await task
    assert.equal(value, fix ? tree : answer)
    return [value === tree, value === answer, arb.auditReport === answer]
  } catch (e) {
    if (e !== error) {
      assert.equal(e.code, 'EAUDITGLOBAL')
      assert(global)
    }
    throw e
  } finally {
    process.off('time', timer)
    provider.load = saved
    assert.equal(arb.options.filterSet, initial)
    assert.equal(arb.options.workspaces, members)
    effects.push(['final', arb.auditReport === prior, arb.auditReport === answer])
  }
}

const tests = async (compare, protect) => {
  for (let mask = 0; mask < 128; ++mask) {
    for (const stop of [null, 'add', 'virtual', 'actual', 'build', 'include', 'exclude',
      'report', 'install', 'finish', 'settled']) {
      const { effects, state } = await compare(trial(mask, stop))
      const failure = !!(mask & 1 || stop && effects.includes(stop))
      assert.equal(!!state.error, failure)
      if (!failure && mask & 8) {
        assert.deepEqual(effects.slice(-5, -1), ['install', ['end', 'audit'], 'finish', 'settled'])
      }
    }
  }
  for (const bad of [true, false, 1, 'x', [], {}, ['start'], ['load', null],
    ['filter', true], ['filter', false, 1], ['result', 'true'], ['other', true]]) {
    const { state } = await protect(() => call('arb.audit', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-audit', 'arborist/index', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
