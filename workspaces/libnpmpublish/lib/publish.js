'use strict'

const { send } = require('../../binary.cjs')
const { call, problem } = require('../../bridge.cjs')
const { hints, prepare } = require('../../registry-options.cjs')
const { sendPrepared } = require('../../registry.cjs')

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
  if (options.provenance === true || options.provenanceFile) {
    await call('publish.plan', fields)
    throw problem('ENOTSUP', 'Publication requires a provenance provider')
  }
  const { metadata, body } = await send('publish.prepare', fields, Buffer.from(tarballData))
  const input = { ...options, method: metadata.method, spec: metadata.spec,
    body: JSON.parse(body.toString('utf8')), ignoreBody: !stage }
  const plan = prepare(metadata.path, input)
  if (plan.base !== metadata.base || plan.method !== metadata.method ||
      plan.url.split('?')[0] !== metadata.url) {
    throw problem('EAPIPROTOCOL', 'Publication target changed')
  }
  const res = await sendPrepared({ ...plan, fixed: 'registry' }, input)
  if (stage) {
    res.stageId = (await res.json()).stageId
  }
  return res
}

module.exports = publish
