'use strict'

const assert = require('node:assert/strict')
const { old, run } = require('./arb-live.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const prepare = require('../../workspaces/arb-ideal-settings.cjs')
const current = require('../../workspaces/arborist/lib/index.js')
const original = old('@npmcli/arborist')
const names = Symbol.for('updateNames')
const all = Symbol.for('updateAll')

// The first tracker follows option processing and precedes any disk
// access. A different exception at any point must reach the comparator.
const settings = (options, values, trace) => async (Api, effects) => {
  const done = new Error('end of options')
  class Probe extends Api {
    addTracker (...args) {
      effects.push(['track', ...args])
      assert.deepEqual(args, ['idealTree'])
      throw done
    }
  }
  const opts = structuredClone(values)
  const arb = new Probe(structuredClone(options))
  // Compare the backing object so JSON and deep equality cannot trigger
  // proxy traps after recording the API's own reads and writes.
  const target = opts.update
  if (trace && opts.update) {
    const log = verb => (target, key, ...args) => {
      effects.push([verb, String(key)])
      return Reflect[verb](target, key, ...args)
    }
    opts.update = new Proxy(opts.update, { get: log('get'), set: log('set') })
  }
  const time = (...args) => effects.push(['time', ...args])
  const saved = arb[names]
  process.on('time', time)
  try {
    if (Api === original) {
      await arb.buildIdealTree(opts)
    } else {
      prepare(arb, {}, opts)
      arb.addTracker('idealTree')
    }
    assert.fail('did not reach tracker')
  } catch (error) {
    if (error !== done) {
      throw error
    }
    return 'parsed'
  } finally {
    process.off('time', time)
    effects.push(['state', arb[names] === opts.update ? target : arb[names], arb[all], saved === arb[names], typeof arb[all],
      arb[names] === opts.update, arb[names] === opts.update?.names,
      arb[names] === arb.options.update, arb[names] === arb.options.update?.names,
      target, arb.options.update, opts.rm, opts.add, arb.idealTree, arb.explicitRequests.size])
  }
}

const tests = async (compare, protect) => {
  const changes = [undefined, null, true, false, [], ['x'], ['a', '@s/b'], ['x', 'x'], ['x@*'],
    { all: true, names: ['x@*'] }, { all: false, names: ['a'] }, { all: 'all' },
    { names: 'q' }, {}, { names: ['p@latest'] }, { all: 0, names: ['z'] }]
  for (const global of [false, true]) {
    for (const add of [undefined, false, [], {}, { length: 0 }, ['x'], 'a', 2]) {
      for (const rm of [undefined, [], ['y'], ['x', 'p@1'], 'xy', ['@pkg/p'], ['file:./a'], {}]) {
        for (const update of changes) {
          await compare(settings({ global, rm: ['other'], update: ['z'] }, { add, rm, update }))
        }
      }
    }
  }
  for (const global of [false, true]) {
    for (const value of [...changes, 'a', 1, ['x@~1', 'y'], [null], [1]]) {
      await compare(settings({ update: value, global }, {}))
      await compare(settings({ rm: value, global }, {}))
    }
  }
  for (const value of ['x', '@s/x', 'x@', 'x@*', 'my-mod@latest', 'x@npm:p', '@s/x@y', '1.2.3',
    '', '*', '../dir', 'a/b', './local', 'file:./pkg', 'bad name', '@bad', 'lab:foo', null, 7,
    { name: 'pkg', rawSpec: '*' }, { raw: 'pkg' }, {}]) {
    await compare(settings({}, { rm: [value] }))
    await compare(settings({}, { update: [value], rm: ['x@2'] }))
  }
  for (const update of changes.filter(v => v && typeof v === 'object')) {
    for (const add of [null, ['a']]) {
      for (const rm of [null, ['b'], ['p@1']]) {
        await compare(settings({ global: true }, { update, add, rm }, true))
      }
    }
  }
  for (const input of [false, [], {}, 'name', [false], [true, 'p'], [null, 'p', null],
    [true, null, 'p'], [false, 3, null], [true, 'p', false], [false, 'p', 'p', 'p']]) {
    const { state } = await protect(() => call('arb.idealSettings', input))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-ideal-settings', 'ideal-settings', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
