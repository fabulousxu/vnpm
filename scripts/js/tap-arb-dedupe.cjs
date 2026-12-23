'use strict'

const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')

t.test('duplicate keys retain their order and identity after a failed virtual load', async t => {
  const arb = new Arborist({ path: t.testdir(), offline: true, ignoreScripts: true, preferDedupe: false })
  const calls = []
  const first = {}
  const second = {}
  const keys = new Map([[first, 3], ['solo', 1], [second, 2], ['removed', 0]])
  const tree = { inventory: { query (name, key) {
    t.equal(name, 'name')
    return arguments.length === 1 ? keys.keys() : { size: keys.get(key) }
  } } }
  arb.loadVirtual = async () => {
    calls.push('virtual')
    throw new Error('missing lock')
  }
  arb.loadActual = async () => {
    calls.push('actual')
    return tree
  }
  arb.reify = async opts => {
    calls.push('reify')
    t.equal(opts.preferDedupe, true)
    t.equal(opts.update.names.length, 2)
    t.equal(opts.update.names[0], first)
    t.equal(opts.update.names[1], second)
    return tree
  }
  t.equal(await arb.dedupe(), tree)
  t.same(calls, ['virtual', 'actual', 'reify'])
  t.equal(arb.options.preferDedupe, false)
})
