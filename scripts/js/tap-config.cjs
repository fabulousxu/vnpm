'use strict'

const t = require('tap')
const Config = require('../vnpm-adapter/workspaces/config')
const options = require('../vnpm-adapter/workspaces/config/lib/definitions')

t.test('vnpm exposes the complete option table', async t => {
  t.equal(Object.keys(options.definitions).length, 191)
  t.equal(options.definitions.registry.default, 'https://registry.npmjs.org/')
  t.equal(typeof Config.prototype.validate, 'function')
  const out = options.flatten({ scope: 'demo', 'save-peer': true, 'save-optional': true })
  t.same(out, { scope: '@demo', projectScope: '@demo', saveType: 'peerOptional' })
})
