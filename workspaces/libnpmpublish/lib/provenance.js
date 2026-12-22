'use strict'

const { constants } = require('node:fs')
const { open } = require('node:fs/promises')
const { call, maxBuffer, problem } = require('../../bridge.cjs')
const sigstore = require('../../sigstore.cjs')

const read = async path => {
  const handle = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK)
  try {
    const before = await handle.stat({ bigint: true })
    if (!before.isFile()) {
      throw problem('EUNSAFEFILE', 'Expected a regular provenance file')
    }
    if (before.size > maxBuffer) {
      throw problem('EAPISIZE', 'Provenance file too large')
    }
    const buf = Buffer.alloc(Number(before.size) + 1)
    let n = 0
    while (n < buf.length) {
      const { bytesRead } = await handle.read(buf, n, buf.length - n, n)
      if (!bytesRead) {
        break
      }
      n += bytesRead
    }
    if (n !== Number(before.size) || before.ctimeNs !== (await handle.stat({ bigint: true })).ctimeNs) {
      throw problem('ESTALE', 'Provenance file changed during read')
    }
    return JSON.parse(buf.subarray(0, n))
  } finally {
    await handle.close()
  }
}

// Inspect and stage the exact object read once from the open descriptor.
// The SDK gets a separate copy. No response may be sent to the registry
// until verification has returned successfully.
const verifyProvenance = async (subject, provenancePath, ...hooks) => {
  let bundle
  try {
    bundle = await read(provenancePath)
  } catch (error) {
    error.message = 'Invalid provenance provided: ' + error.message
    throw error
  }
  try {
    await call('publish.inspect', [subject, bundle])
  } catch (error) {
    if (error.name === 'SyntaxError') {
      throw new SyntaxError(error.message)
    }
    throw error
  }
  const payload = JSON.stringify(bundle)
  if (hooks.length) {
    await hooks[0](JSON.parse(payload))
  }
  await sigstore.verify(JSON.parse(payload))
  return bundle
}

module.exports = { verifyProvenance }
