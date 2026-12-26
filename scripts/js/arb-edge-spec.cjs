'use strict'

// workspaces/arborist/test/edge.js: getters can mutate overrides, move
// the source, or invalidate a successful probe before the second read.
const assert = require('node:assert/strict')
const { run } = require('./arb-live.cjs')
const Native = require('../../workspaces/arborist/lib/edge.js')

const fields = ['devDependencies', 'optionalDependencies', 'dependencies', 'peerDependencies']

const observe = (mode, virtual, stop = 0) => (Edge, events) => {
  const interrupt = new Error('interrupt ' + stop)
  const read = (key, value) => {
    events.push(key)
    if (events.length === stop) {
      throw interrupt
    }
    return value
  }
  const from = { edgesOut: new Map(), addEdgeOut () {}, resolve () {} }
  const edge = new Edge({ type: 'prod', name: 'x', spec: '^1', from })
  const retained = { id: 'identity' }
  let calls = 0
  const scope = mode === 'noRule' ? undefined : {
    get name () {
      assert.equal(this, scope)
      return read('name', mode === 'mismatch' ? 'z' : 'x')
    },
    get value () {
      assert.equal(this, scope)
      const n = read('value', ++calls)
      if (mode === 'empty') {
        return null
      }
      if (mode === 'wildcard' && n === 2) {
        return '*'
      }
      if (mode === 'literal') {
        return n === 4 ? retained : '2'
      }
      if (mode === 'notString') {
        return 1
      }
      if (mode === 'conversion' && n === 5) {
        return { [Symbol.toPrimitive] (hint) { return read(hint, hint === 'string' ? '$actual' : '$wrong') } }
      }
      return n === 4 ? '$target' : '$other'
    },
  }
  Object.defineProperty(edge, 'overrides', {
    get () {
      assert.equal(this, edge)
      return read('override', scope)
    },
  })
  const pkg = group => {
    let hits = 0
    const result = {}
    for (const key of fields) {
      const map = {
        get target () {
          assert.equal(this, map)
          read(group + '.' + key + '.target')
          const found = group === 'local'
            ? key === 'peerDependencies' && ['fallback', 'localFlip'].includes(mode)
            : key === 'optionalDependencies' && ['found', 'fallback'].includes(mode)
          if (found) {
            if (++hits === 1) {
              return 'probe'
            }
            const flip = mode === 'localFlip' || (mode === 'fallback' && group !== 'local')
            return flip ? '' : retained
          }
          return key === 'dependencies' && group !== 'local' && mode === 'fallback' ? 'too late' : ''
        },
      }
      Object.defineProperty(result, key, {
        get () {
          assert.equal(this, result)
          return read(group + '.' + key, map)
        },
      })
    }
    return result
  }
  const root = which => ({
    get package () {
      return read(which, mode === 'nullPackage' ? null : pkg(which))
    },
  })
  let probes = 0
  Object.defineProperties(from, {
    package: { get () { return read('local', pkg('local')) } },
    root: { get () { return read('root', root('project')) } },
    sourceReference: {
      get () {
        const ref = { get root () { return read('source.root', root('source')) } }
        const n = read('sourceReference', ++probes)
        if (mode === 'detach') {
          edge.detach()
        }
        return virtual && !(mode === 'moved' && n > 1) ? ref : null
      },
    },
  })
  try {
    const value = edge.spec
    return [value, value === retained, edge.from === from]
  } catch (error) {
    if (stop) {
      assert.equal(error, interrupt)
    }
    throw error
  }
}

const tests = async compare => {
  for (const mode of ['noRule', 'empty', 'wildcard', 'mismatch', 'literal', 'notString',
    'found', 'fallback', 'localFlip', 'missing', 'conversion', 'nullPackage', 'detach', 'moved']) {
    for (const virtual of [false, true]) {
      const { effects, state } = await compare(observe(mode, virtual))
      if (mode === 'conversion') {
        assert.equal(effects.at(-1), 'string')
        assert.equal(state.error.message, 'Unable to resolve reference $actual')
      }
      for (let i = 1; i <= effects.length; ++i) {
        const cut = await compare(observe(mode, virtual, i))
        assert.equal(cut.state.error.message, 'interrupt ' + i)
        assert.deepEqual(cut.effects, effects.slice(0, i))
      }
    }
  }
}

run('arb-edge-spec', 'edge', Native, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
