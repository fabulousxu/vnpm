'use strict'

const assert = require('node:assert/strict')
const { mkdirSync, writeFileSync, readFileSync, existsSync, unlinkSync, renameSync } = require('node:fs')
const { resolve, basename } = require('node:path')
const { run } = require('./arb-live.cjs')
const { initialize, load } = require('../../workspaces/arb-loader.cjs')
const { callSync } = require('../../workspaces/bridge.cjs')

const handlers = new WeakMap()
class NpmExtension {
  constructor (options) {
    initialize(this, options)
  }

  async load () {
    handlers.set(this, await load(this))
  }
}

const tests = async (compare, protect, contrast) => {
  let serial = 0
  const create = (lib, tag, source) => {
    // Distinct physical locations keep Node's ESM cache from serving the
    // reference module to the candidate or vice versa.
    const root = resolve('sample ' + serial++)
    mkdirSync(root)
    const file = resolve(root, '.npm-extension.' + tag)
    const marker = resolve(root, 'loaded')
    const prefix = tag === 'mjs'
      ? "import { appendFileSync } from 'node:fs'; import { n } from './sibling.mjs';"
      : "const { appendFileSync } = require('node:fs'); const { n } = require('./sibling.cjs');"
    writeFileSync(resolve(root, 'sibling.mjs'), 'export const n = 42')
    writeFileSync(resolve(root, 'sibling.cjs'), 'exports.n = 42')
    const body = prefix + 'appendFileSync(' + JSON.stringify(marker) + ', String(n));\n' + source
    writeFileSync(file, body)
    return { root, file, marker, instance: new lib({ root }), body }
  }
  for (const options of [undefined, {}, { root: false }, { root: null }, { root: resolve('absent') }]) {
    await compare(async lib => {
      const instance = new lib(options)
      assert.equal(await instance.load(), undefined)
      return instance
    })
  }
  for (const tag of ['mjs', 'cjs']) {
    const valid = tag === 'mjs' ? 'export function transformManifest (p) { return p }'
      : 'module.exports = { transformManifest (p) { return p } }'
    for (const source of [valid, '', 'throw new Error("hello")', '<<<', ...(tag === 'mjs' ? [
      'export default { transformManifest () {} }',
      'export const transformManifest = null; export default { transformManifest () {} }',
      'export const transformManifest = 0; export default { transformManifest () {} }',
      'export async function transformManifest () {}',
    ] : [
      'module.exports = null',
      'module.exports = { default: { transformManifest () {} } }',
      'exports.transformManifest = "wrong"',
      'module.exports = { get transformManifest () { throw new Error("getter") } }',
    ])]) {
      const result = await compare(async (lib, events) => {
        const { instance, marker, root, file } = create(lib, tag, source)
        assert.equal(instance.root, root)
        assert.equal(instance.path, file)
        assert.equal(instance.present, true)
        events.push(instance.format, basename(instance.path), Object.keys(instance))
        const initial = instance.hash
        try {
          assert.equal(await instance.load(), undefined)
          if (lib === NpmExtension) {
            assert.equal(typeof handlers.get(instance), 'function')
          }
          assert.equal(await instance.load(), undefined)
          assert.equal(instance.hash, initial)
          return instance.format
        } finally {
          events.push(existsSync(marker) ? readFileSync(marker, 'utf8') : null)
        }
      })
      if (source === valid) {
        assert.equal(result.state.error, undefined)
        assert.equal(result.effects.at(-1), tag === 'mjs' ? '42' : '4242')
      }
    }
    for (const change of ['bytes', 'path', 'hash', 'root']) {
      const { js, candidate } = await contrast(async (lib, events) => {
        const { instance, file, marker, root, body } = create(lib, tag, valid)
        const replacement = resolve(root, 'replacement.' + tag)
        writeFileSync(replacement, body.replace('String(n)', '"replacement"'))
        if (change === 'bytes') {
          renameSync(replacement, file)
        } else if (change === 'path') {
          instance.path = replacement
        } else {
          instance[change] += '-changed'
        }
        try {
          await instance.load()
        } finally {
          events.push(existsSync(marker) ? readFileSync(marker, 'utf8') : null)
        }
      })
      assert.equal(js.state.error, undefined)
      assert.deepEqual(js.effects, ['path', 'bytes'].includes(change) ? ['replacement'] : ['42'])
      assert.deepEqual(candidate.effects, [null])
      assert.equal(candidate.state.error.properties[1][0][3][1], 'ESTALE')
    }
    const absent = await protect(async lib => {
      const { instance, file, marker } = create(lib, tag, valid)
      unlinkSync(file)
      await assert.rejects(instance.load(), { code: 'ESTALE' })
      assert.equal(existsSync(marker), false)
      return true
    })
    assert.deepEqual(absent.state.value, ['boolean', true])
  }
  for (const data of [null, ['export', 0, true], ['load', {}, {}, ''], ['load', [], null, true],
    ['load', ['', '', 'bad', ''], ['', '', 'bad', ''], '']]) {
    const result = await protect(() => callSync('arb.loader', data))
    assert.equal(result.state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}
run('arb-loader', 'npm-extension', NpmExtension, tests)
  .catch(error => { console.error(error); process.exitCode = 1 })
