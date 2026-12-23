'use strict'

const fs = require('node:fs')
const t = require('tap')
const Arborist = require('../vnpm-adapter/workspaces/arborist')

t.test('forward the same options to the serializer and preserve its error', async t => {
  const path = t.testdir({ 'package.json': '{"name":"app","version":"1.0.0"}' })
  const arb = new Arborist({ path, offline: true, ignoreScripts: true })
  const options = { format: false }
  const text = await arb.lockfileString(options)
  t.equal(text.includes('\n'), false)
  t.equal(JSON.parse(text).version, '1.0.0')
  const tree = arb.idealTree
  const error = new Error('cannot serialize')
  tree.meta.toString = input => {
    t.equal(input, options)
    throw error
  }
  t.equal(await arb.lockfileString(options).catch(e => e), error)
  t.equal(arb.idealTree, tree)
  t.same(fs.readdirSync(path), ['package.json'])
})
