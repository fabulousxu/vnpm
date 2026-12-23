'use strict'

const t = require('tap')
const format = require('../vnpm-adapter/workspaces/arb-lock-format.cjs')
const Shrink = require('../vnpm-adapter/workspaces/arborist/lib/shrinkwrap.js')

t.test('canonical fields, shared objects and explicit formatting', t => {
  const x = { version: '1', name: 'a' }
  const data = { z: x, version: '2', packages: { x }, a: 2, name: 'b' }
  const state = { toJSON: () => data }
  const text = '{"name":"b","version":"2","a":2,"packages":{"x":{"name":"a","version":"1"}},"z":{"name":"a","version":"1"}}'
  t.equal(format(state, Shrink.keyOrder, { format: false }), text)
  t.equal(format(state, Shrink.keyOrder), JSON.stringify(JSON.parse(text), null, 2) + '\n')
  state.newline = '\r\n'
  state.indent = '   '
  t.equal(format(state, Shrink.keyOrder, { format: 1 }),
    (JSON.stringify(JSON.parse(text), null, 1) + '\n').replace(/\n/g, '\r\n'))
  t.equal(data.z, data.packages.x)
  t.strictSame(Object.keys(x), ['version', 'name'])
  t.end()
})
