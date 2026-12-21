'use strict'

const assert = require('node:assert/strict')
const { join } = require('node:path')
const { appendFileSync } = require('node:fs')
const { inspect } = require('node:util')
const { sri } = require('./archive-http.cjs')
const pacote = require(join(process.argv[2], 'node_modules/pacote'))
const source = require('../../workspaces/pack-source.cjs')
const candidate = require('../../workspaces/pack-registry.cjs')
const { call } = require('../../workspaces/bridge.cjs')

const version = '1.2.3'
const registry = 'https://example.invalid/r/'
const tarball = registry + 'pkg/-/file.tgz'
const integrity = sri('sha512', Buffer.of(1, 2, 3))
const signatures = [{ sig: 'synthetic', keyid: 'id' }]
const attestations = { url: registry + 'attestation' }
const normal = { tarball, integrity, signatures, attestations }

const observe = async (original, entry, doc, opts) => {
  const data = structuredClone(doc)
  const src = data.versions?.[version] || data.stagedVersions?.versions?.[version]
  const refs = { deps: src.dependencies, scripts: src.scripts, bundle: src.bundledDependencies,
    overrides: src.overrides, funding: src.funding, dist: src.dist, bin: src.bin }
  const memory = {
    has: key => {
      const format = opts.fullMetadata || opts.before ? 'full:' : 'corgi:'
      assert.equal(key, format + registry + entry.name.replace('/', '%2f'))
      return true
    },
    get: () => data,
  }
  const options = { ...opts, registry, packumentCache: memory, offline: true }
  let result
  try {
    const value = original ? await pacote.manifest(entry.spec, options)
      : (await candidate.manifest(entry, options)).pkg
    result = { value, keys: Object.keys(value), identity: value === src,
      deps: value.dependencies === refs.deps, scripts: value.scripts === refs.scripts,
      bundle: value.bundleDependencies === refs.bundle, funding: value.funding === refs.funding,
      overrides: value.overrides === refs.overrides, dist: value.dist === refs.dist, bin: value.bin === refs.bin,
      signatures: value._signatures === refs.dist?.signatures,
      attestations: value._attestations === refs.dist?.attestations }
  } catch (error) {
    if (error instanceof assert.AssertionError) {
      throw error
    }
    result = { error: { name: error.name, message: error.message, code: error.code,
      keys: Object.keys(error), own: { ...error } } }
  }
  const row = { result, data, refs }
  appendFileSync('metadata.jsonl', JSON.stringify({ original, entry, opts, row }) + '\n')
  return row
}

const main = async () => {
  let direct = 0
  let failed = 0
  let contrasts = 0
  let protection = 0
  const compare = async (entry, doc, opts, error) => {
    const a = await observe(true, entry, doc, opts)
    const b = await observe(false, entry, doc, opts)
    assert.deepStrictEqual(b, a, inspect({ direct, spec: entry.spec, opts, a: a.result, b: b.result }, { depth: 3 }))
    assert.equal(a.result.error?.code, error)
    if (error) {
      failed++
    } else {
      assert(a.result.value)
    }
    ++direct
  }
  for (const spec of ['pkg', 'pkg@^1', '@s/demo@1.2.3', 'alias@npm:@s/demo@1', 'alias@npm:pkg@next']) {
    const entry = { spec, ...await source.plan(spec, {}) }
    const { name } = entry
    const from = (fields, flags = {}) => {
      const obj = { name, version, dist: normal, bin: './cli', ...fields }
      const doc = { name, 'dist-tags': { latest: version, next: version },
        versions: { [version]: obj }, time: { [version]: '2023-10-10T10:00:00.000Z' } }
      if (flags.staged) {
        doc.stagedVersions = { versions: doc.versions }
        doc.versions = {}
      }
      return doc
    }
    const deps = { p: '1', q: '2' }
    for (const extra of [{}, { bundledDependencies: ['p'] }, { bundledDependencies: true, dependencies: deps },
      { bundledDependencies: false }, { bundleDependencies: true, dependencies: deps },
      { bundleDependencies: { p: true, q: false } }, { bundleDependencies: null },
      { bundleDependencies: ['q'], bundledDependencies: ['p'] }, { overrides: {} }, { overrides: 'oops' },
      { overrides: { p: '1' } }, { overrides: [] }, { dependencies: deps, optionalDependencies: { p: '2' } },
      { dependencies: deps, optionalDependencies: deps, bundleDependencies: true },
      { scripts: { begin: './node_modules/.bin/run', skip: false, no: 1, other: null } },
      { scripts: 'invalid' }, { scripts: [false, 'air', 1] }, { scripts: null },
      { funding: 'https://example.invalid/fund' }, { funding: { url: 'https://example.invalid/fund' } },
      { funding: '' }, { bin: ['bin/p', 'bin/q'] }, { bin: null, directories: { bin: 'none' } },
      { _id: name + '@' + version, _resolved: 'file:/outside', _integrity: 'unused', _time: 'later', _custom: true },
      { dist: { tarball } }, { dist: { tarball, shasum: '1f'.repeat(20) } },
      { dist: { tarball, integrity } }]) {
      for (const opts of [{}, { avoid: '1.x' }, { fullMetadata: true, before: new Date('2024-01-01') }]) {
        await compare(entry, from(extra), opts)
      }
    }
    await compare(entry, from({}, { staged: true }), { includeStaged: true })
    await compare(entry, from({}), { integrity: 'sha512-wrong' }, 'EINTEGRITY')
    await compare(entry, from({}), { integrity: sri('sha1', Buffer.of(2)) })
    await compare(entry, from({ dist: { tarball, signatures, attestations } }), { integrity })
    for (const extra of [{ name: 'different' }, { _id: 'other@1.2.3' }, { version: '1.2.4' }]) {
      const doc = from(extra)
      const a = await observe(true, entry, doc, {})
      const b = await observe(false, entry, doc, {})
      assert(a.result.value)
      assert.equal(b.result.error.code, 'EMANIFESTMISMATCH')
      assert.equal(b.result.error.own.found, extra._id || (extra.name || name) + '@' + (extra.version || version))
      ++contrasts
    }
    for (const [dist, why] of [[null, 'EPACKUNSAFE'], [{}, 'EPACKUNSAFE'],
      [{ tarball: 'file:/outside' }, 'ERR_INVALID_URL'], [{ tarball: 'git+http://example.invalid' }, 'ERR_INVALID_URL'],
      [{ tarball: 'https://fake:token@example.invalid' }, 'ERR_INVALID_URL']]) {
      const row = await observe(false, entry, from({ dist, _resolved: tarball }), {})
      assert.equal(row.result.error.code, why)
      protection++
    }
  }
  const doc = { name: 'p', version, dist: normal }
  for (const [arg, code] of [[null, 'EAPIPROTOCOL'], [['p', '*', null, doc, [true]], 'EAPIPROTOCOL'],
    [['p', '*', null, doc, []], 'EMANIFESTMISMATCH'],
    [['p', '*', null, doc, [version, '2.0.0']], 'EMANIFESTMISMATCH']]) {
    await assert.rejects(call('pack.registry', arg), { code })
    appendFileSync('metadata.jsonl', JSON.stringify({ original: false, arg, code }) + '\n')
    protection++
  }
  console.log(JSON.stringify({ direct, failed, contrasts, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
