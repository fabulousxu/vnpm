'use strict'

const { relative } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const { patchIntegrity, applyPatchToDir } = require('./arborist/lib/patch.js')
const { read } = require('./arb-discovery.cjs')
const rules = call('arb.reifyPatch', null)
const step = (...args) => call('arb.reifyPatch', args)

const load = (arb, node, file) => {
  const absolute = call('arb.patches', ['path', arb.path, file])
  let bytes
  try {
    bytes = read(absolute)
  } catch (error) {
    if (error.code === 'EUNSAFEFILE') {
      return call('arb.patches', ['unsafe', file])
    }
    if (!['EACCES', 'EISDIR', 'EPERM'].includes(error.code)) {
      throw error
    }
  }
  if (!bytes) {
    return step('missing', node.name, file)
  }
  return bytes
}

// Reread and verify the same byte buffer that the patcher will consume.
// Ignore policy applies only to application errors, never to unreadable
// registrations, stale integrity, or a failed adapter call.
module.exports = async (arb, node) => {
  if (!node.patched) {
    return
  }
  const { path: file, integrity } = node.patched
  const bytes = load(arb, node, file)
  const expected = typeof integrity === 'string' ? integrity : null
  step('verify', node.name, file, expected, patchIntegrity(bytes))
  call('arb.reifyLink', ['slot', relative(arb.path, node.path)])
  try {
    await applyPatchToDir({ patch: bytes, cwd: node.path })
  } catch (error) {
    const mode = choose(rules.action, {
      internal: () => String(error.code).startsWith('EAPI'),
      ignore: () => arb.options.ignorePatchFailures, store: () => node.isInStore,
    })
    if (mode === 'throw') {
      throw error
    }
    if (mode === 'reject') {
      return step('reject', node.name, file)
    }
    for (const message of step('clear', node.name, file, String(error.message))) {
      process.emit('log', 'warn', 'patch', message)
    }
    node.patched = null
  }
}
