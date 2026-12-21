'use strict'

const { createPublicKey } = require('node:crypto')
const { call, problem } = require('./bridge.cjs')

// Pacote associates keys with exactly this host and pathname, including
// any trailing slash. Never use another scope's key as a fallback.
const keys = (registry, opts) => {
  const site = new URL(registry)
  return opts[`//${site.host}${site.pathname}:_keys`] || []
}

// Export only public key material to the core verifier. The caller can
// supply either PEM or Node's already decoded public KeyObject.
const publicKey = ({ keyid, pemkey, expires }) => {
  try {
    const publicPart = pemkey?.type === 'public' ? pemkey : createPublicKey(pemkey)
    const key = publicPart.export({ type: 'spki', format: 'der' }).toString('base64')
    return { keyid, key, expires: expires || null }
  } catch {
    throw problem('EINVALIDSIGNATUREKEY', 'Invalid registry public key')
  }
}

const verify = async (registry, pkg, time, input, opts) => {
  const signatures = pkg.dist.signatures || []
  if (!Array.isArray(signatures)) {
    throw problem('EINVALIDSIGNATURE', 'Invalid registry signature list')
  }
  const ids = new Set(signatures.map(sig => sig?.keyid))
  // The first key with the requested id wins, even if a later record
  // has the same id or a later expiry.
  const ring = keys(registry, opts).filter(item => ids.delete(item.keyid)).map(publicKey)
  const signed = await call('pack.signatures', [
    pkg.name, pkg.version, pkg._resolved, time, input, signatures, ring,
  ])
  if (signed !== !!signatures.length) {
    throw problem('EVERIFIER', 'Unexpected registry signature result')
  }
}

module.exports = { verify, keys, publicKey }
