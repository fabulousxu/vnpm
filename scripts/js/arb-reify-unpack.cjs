'use strict'

const assert = require('node:assert/strict')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const current = require('../../workspaces/arborist')
const original = old('@npmcli/arborist')
const unpack = Symbol.for('unpackNewModules')
const reify = Symbol.for('reifyNode')

const trial = (mask, kind, failure) => async (Api, effects) => {
  const arb = new Api({ path: resolve('project'), offline: true })
  const item = (id, action, flags) => {
    const node = {
      id, get isRoot () { effects.push(['root', id]); return !!(flags & 1) },
      get inDepBundle () { effects.push(['bundle', id]); return !!(flags & 2) },
    }
    return {
      get ideal () { effects.push(['ideal', id]); return flags & 4 ? null : node },
      get action () { effects.push(['action', id]); return action },
      children: [],
    }
  }
  const root = item('root', 'CHANGE', 1)
  const a = item('a', kind, mask)
  const b = item('b', 'ADD', mask >> 3)
  const c = item('c', 'CHANGE', 0)
  const d = item('d', 'ADD', 0)
  root.children.push(a, b, c)
  b.children.push(d, root)
  a.children.push(c, d)
  c.children.push(a, b)
  d.children = undefined
  arb.diff = root
  const jobs = []
  arb[reify] = node => {
    effects.push(['start', node.id])
    if (node.id === 'c' && (mask & 32)) {
      c.children.push(item('inserted', 'ADD', 0))
    }
    return new Promise((accept, reject) => {
      const i = jobs.length
      jobs.push(() => {
        effects.push(['finish', node.id])
        if (failure === 'all' || (failure === 'last' && i === jobs.length - 1)) {
          reject(Object.assign(new Error(node.id), { code: 'EINSTALL' }))
        } else {
          accept(node)
        }
      })
    })
  }
  const timer = (...event) => effects.push(['time', ...event])
  process.on('time', timer)
  try {
    const pending = arb[unpack]()
    effects.push(['pending', pending instanceof Promise, jobs.length])
    let done = false
    const complete = pending.finally(() => {
      done = true
      effects.push(['settled'])
    })
    for (const job of jobs.slice().reverse()) {
      assert(!done)
      job()
      await Promise.resolve()
    }
    return await complete
  } finally {
    process.off('time', timer)
  }
}

const tests = async (compare, protect) => {
  for (const kind of ['CHANGE', 'ADD', 'REMOVE', null]) {
    for (let mask = 0; mask < 64; mask++) {
      for (const failure of [null, 'last', 'all']) {
        const { state, effects } = await compare(trial(mask, kind, failure))
        assert.equal(!!state.error, !!failure)
        const starts = effects.filter(e => e[0] === 'start').map(e => e[1])
        assert.deepEqual(starts.slice(0, 1), ['c'])
        assert.equal(new Set(starts).size, starts.length)
        if (failure) {
          assert.equal(state.error.message, failure === 'last' ? starts.at(-1) : 'c')
        }
      }
    }
  }
  for (const bad of [3, true, false, [], {}, ['CHANGE']]) {
    const { state } = await protect(() => call('arb.reifyUnpack', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-unpack', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
