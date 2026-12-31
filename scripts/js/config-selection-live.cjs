'use strict'

// @npmcli/config/lib/definitions/definitions.js flatten hooks can be invoked
// on live objects. Preserve individual getter observations and partial writes.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const { runCases } = require('./api-live.cjs')
const Definition = require('../../workspaces/config/lib/definitions/definition.js')
const native = require('../../workspaces/config/lib/definitions').definitions
const original = createRequire(resolve(process.argv[2], 'package.json'))('@npmcli/config/lib/definitions').definitions
const tag = '@npmcli/config/lib/definitions/definition.js'

const keys = ['save-bundle', 'save-exact', 'save-prefix', 'ignore-scripts', 'otp', 'global', 'location',
  'package-lock', 'package-lock-only', 'global-style', 'legacy-bundling']

const tests = async compare => {
  let failed = 0
  for (const name of keys) {
    for (const first of [false, null, undefined, 0, '', 'global', true, 'object']) {
      for (const stop of [0, 1, 2, 3, 4, 5]) {
        const result = await compare(tag, (C, opts, effects) => {
          const defs = C === Definition ? native : original
          const token = Object.freeze({ marker: 'unchanged' })
          const initial = first === 'object' ? token : first
          const reads = new Map()
          const event = (kind, side, key, value) => {
            effects.push([kind, side, key, value, value === token])
            if (effects.length === stop) {
              throw new Error('interrupted at ' + stop)
            }
          }
          const object = side => new Proxy({}, {
            get (obj, key) {
              const id = side + '/' + key
              const index = reads.get(id) || 0
              reads.set(id, index + 1)
              // Setters may transform their argument. Re-reading it is observable.
              const value = index ? !initial : Object.hasOwn(obj, key) ? token : initial
              event('get', side, key, value)
              return value
            },
            set (obj, key, value) {
              event('set', side, key, value)
              obj[key] = value
              return true
            },
          })
          return defs[name].flatten(name, object('input'), object('flat'))
        })
        if (result.state.error) {
          assert.equal(result.state.error.message, 'interrupted at ' + stop)
          assert.equal(result.effects.length, stop)
          failed++
        } else {
          assert.ok(!stop || result.effects.length < stop)
        }
      }
    }
  }
  assert.ok(failed > 0)
}

runCases('config-selection-live.jsonl', { [tag]: Definition }, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
