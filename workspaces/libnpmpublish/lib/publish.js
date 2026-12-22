'use strict'

const { send } = require('../../binary.cjs')
const { call, problem } = require('../../bridge.cjs')
const { hints, prepare } = require('../../registry-options.cjs')
const { sendPrepared } = require('../../registry.cjs')
const { environment } = require('../../publication-ci.cjs')
const { log } = require('../../log.cjs')
const { generateProvenance, verifyProvenance } = require('./provenance.js')

// Snapshot the same fields used to authorize the operation. In particular
// JSON conversion must never make an inherited private marker disappear.
const manifestInput = manifest => {
  if (manifest.private) {
    return { private: true }
  }
  if (manifest.packageExtensions !== undefined) {
    return { packageExtensions: true }
  }
  const result = { ...manifest }
  if (typeof result.toJSON === 'function') {
    throw problem('EINVALIDPACKAGEMANIFEST', 'Custom manifest serialization is unsupported')
  }
  return result
}

const visible = async (path, metadata, options) => {
  if (path === null) {
    return null
  }
  const input = { ...options, registry: metadata.base, spec: metadata.spec,
    body: undefined, ignoreBody: false, method: 'GET' }
  const plan = prepare(path, input)
  if (plan.base !== metadata.base) {
    throw problem('EAPIPROTOCOL', 'Visibility registry changed')
  }
  try {
    const result = await sendPrepared({ ...plan, fixed: 'registry' }, input)
    return (await result.json()).public === true
  } catch (error) {
    if (error.code === 'E404' && error.statusCode === 404) {
      return false
    }
    throw error
  }
}

const automatic = async (fields, bytes, options, metadata) => {
  const env = environment()
  const path = await call('publish.permission', [fields, env])
  const evidence = await visible(path, metadata, options)
  const provider = await call('publish.permission', [fields, env, evidence])
  // Visibility diagnostics precede archive errors. No signing operation
  // is attempted until the actual attachment passes the archive checks.
  await send('publish.prepare', fields, bytes)
  const context = { env }
  const bundle = await generateProvenance([metadata.subject], options, context)
  const packet = await send('publish.attach', [fields, bundle], bytes)
  const { command = 'publish' } = options
  log.notice(command, 'Signed provenance statement with source and build information from ' + provider)
  if (context.transparencyLogUrl) {
    packet.transparencyLogUrl = context.transparencyLogUrl
    log.notice(command, 'Provenance statement published to transparency log: ' + context.transparencyLogUrl)
  }
  return packet
}

const proven = async (fields, bytes, options) => {
  const job = [fields, options.provenance === true, !!options.provenanceFile, !!options.offline]
  const { metadata } = await send('publish.subject', job, bytes)
  if (metadata.kind === 'supplied') {
    let packet
    await verifyProvenance(metadata.subject, options.provenanceFile, async bundle => {
      packet = await send('publish.attach', [fields, bundle], bytes)
    })
    if (!packet) {
      throw problem('EAPIPROTOCOL', 'Missing provenance attachment')
    }
    return packet
  }
  if (metadata.kind !== 'generate') {
    throw problem('EAPIPROTOCOL', 'Unexpected provenance mode')
  }
  return automatic(fields, bytes, options, metadata)
}

const publish = async (manifest, tarballData, opts) => {
  const pkg = manifestInput(manifest)
  const options = { access: null, defaultTag: 'latest', algorithms: ['sha512'], ...opts, spec: '' }
  const stage = !!options.stage
  const fields = [pkg, process.versions.node, options.npmVersion, options.access, options.defaultTag,
    [].concat(options.algorithms), stage, !!options.dryRun, hints('', options, {})]
  if (!Buffer.isBuffer(tarballData)) {
    await call('publish.plan', fields)
    throw problem('EINVALIDTARBALL', 'Expected a tarball Buffer')
  }
  const bytes = Buffer.from(tarballData)
  const { metadata, body, transparencyLogUrl } = options.provenance === true || options.provenanceFile
    ? await proven(JSON.parse(JSON.stringify(fields)), bytes, options)
    : await send('publish.prepare', fields, bytes)
  const input = { ...options, method: metadata.method, spec: metadata.spec,
    body: JSON.parse(body.toString('utf8')), ignoreBody: !stage }
  const plan = prepare(metadata.path, input)
  if (plan.base !== metadata.base || plan.method !== metadata.method ||
      plan.url.split('?')[0] !== metadata.url) {
    throw problem('EAPIPROTOCOL', 'Publication target changed')
  }
  const res = await sendPrepared({ ...plan, fixed: 'registry' }, input)
  if (transparencyLogUrl) {
    res.transparencyLogUrl = transparencyLogUrl
  }
  if (stage) {
    res.stageId = (await res.json()).stageId
  }
  return res
}

module.exports = publish
