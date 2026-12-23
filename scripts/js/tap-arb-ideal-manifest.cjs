'use strict'

const t = require('tap')
const { fetch, check } = require('../vnpm-adapter/workspaces/arb-ideal-manifest.cjs')
const { resolve } = require('../vnpm-adapter/workspaces/arb-spec.cjs')

t.test('lock selection precedes cache reuse, policy is checked per owner', async t => {
  let lookups = 0
  const spec = resolve('q', 'file:./local.tgz')
  const pinned = resolve('p', '1.0.0')
  const arb = {
    idealTree: { meta: { checkYarnLock (value, options) {
      t.equal(value, spec)
      options.integrity = 'example'
      lookups++
      return pinned
    } } },
    options: { allowFile: 'root', before: '2020-01-01', minReleaseAgeExclude: ['q'] },
    auditReport: new Map([['q', { range: '^2' }]]),
  }
  const owner = { from: { isWorkspace: true } }
  const state = {
    manifests: new Map(), manifest: async () => { throw new Error('no metadata') },
  }
  await t.rejects(fetch(arb, state, spec, owner), { message: 'no metadata' })
  t.equal(state.manifests.size, 0)
  const result = { name: 'p', version: '1.0.0' }
  state.manifest = async (value, options) => {
    t.equal(value, pinned)
    t.equal(options._isRoot, true)
    t.equal(options.fullMetadata, true)
    t.equal(options.integrity, 'example')
    t.equal(options.before, null)
    t.equal(options.avoid, '^2')
    return result
  }
  t.equal(await fetch(arb, state, spec, owner), result)
  t.equal(state.manifests.get(pinned.raw), result)
  state.manifest = () => t.fail('expected cache hit')
  t.equal(await fetch(arb, state, spec, owner), result)
  await t.rejects(fetch(arb, state, spec), { code: 'EALLOWFILE', package: spec.toString() })
  t.equal(lookups, 3)
  arb.options.allowFile = 'none'
  t.throws(() => check(arb, spec, owner), { code: 'EALLOWFILE' })
  arb.options.allowFile = false
  t.throws(() => check(arb, spec), { code: 'EALLOWFILE' })
  t.equal(check(arb, spec, owner), undefined)
  t.equal(check(arb, pinned), undefined)
  t.equal(check({ options: {} }, spec), undefined)
})

t.test('a pending read is not a completed cache entry', async t => {
  const spec = resolve('p', '^1')
  const arb = { idealTree: { meta: { checkYarnLock: s => s } }, options: {} }
  const pending = []
  const state = { manifests: new Map(), manifest: () => new Promise(done => pending.push(done)) }
  const a = fetch(arb, state, spec)
  const b = fetch(arb, state, spec)
  t.equal(pending.length, 2)
  pending[1]({ n: 2 })
  t.strictSame(await b, { n: 2 })
  pending[0]({ n: 1 })
  t.strictSame(await a, { n: 1 })
  t.strictSame(await fetch(arb, state, spec), { n: 1 })
})
