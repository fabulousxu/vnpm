'use strict'

const { createPublicKey } = require('node:crypto')
const { join } = require('node:path')
const { homedir } = require('node:os')
const { sendPrepared } = require('./registry.cjs')
const { hints, configure, config } = require('./registry-options.cjs')
const { metadata } = require('./packument.cjs')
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

const attest = async (registry, pkg, wanted, input, opts) => {
  const descriptor = { url: pkg.dist.attestations.url }
  const subject = [pkg.name, pkg.version, pkg._resolved, wanted, input, descriptor]
  const source = config(opts)
  const [inherit, request, plan] = await call('pack.attestationRoute',
    [subject, registry, opts.strictSSL !== false, hints('', opts, source)])
  if (!inherit) {
    throw problem('EUNSAFEURL', 'Invalid registry attestation endpoint')
  }
  const options = { ...opts, integrity: null, method: 'GET', body: undefined, ignoreBody: false }
  const response = await sendPrepared(configure(options, source, request, plan), options)
  const body = await metadata(response)
  const ids = new Set()
  if (Array.isArray(body?.attestations)) {
    for (const item of body.attestations) {
      const id = item?.bundle?.dsseEnvelope?.signatures?.[0]?.keyid
      if (id) {
        ids.add(id)
      }
    }
  }
  const ring = keys(registry, opts).filter(item => ids.delete(item.keyid)).map(publicKey)
  const cache = opts.tufCache || join(homedir(), '.npm', '_tuf')
  try {
    const checked = await call('pack.attestations', [subject, body, ring, cache, !!opts.offline])
    if (checked !== true) {
      throw problem('EVERIFIER', 'Unexpected attestation result')
    }
  } catch (error) {
    if (error.code === 'EATTESTATIONVERIFY' && error.keyid === null) {
      error.keyid = undefined
    }
    throw error
  }
  return body.attestations
}

module.exports = { verify, attest, keys, publicKey }
