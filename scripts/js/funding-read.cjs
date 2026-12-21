'use strict'

const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const reference = require(resolve(process.argv[2], 'workspaces/libnpmfund'))
const subject = require('../../workspaces/libnpmfund')
const { observe, capture } = require('./funding-observe.cjs')

assert.deepStrictEqual(Object.keys(subject), Object.keys(reference))
for (const key of Object.keys(reference)) {
  assert.equal(subject[key].name, reference[key].name)
  assert.equal(subject[key].length, reference[key].length)
  assert.equal(subject[key].constructor.name, reference[key].constructor.name)
}

const invoke = async (impl, opts) => {
  let promise
  const result = observe(() => (promise = impl.read(opts)), opts)
  assert(promise instanceof Promise)
  return { immediate: opts?.registry, result: await result }
}

const main = async () => {
  const { trials, jobs: inputs, custom } = JSON.parse(readFileSync(0, 'utf8'))
  let count = 0
  let failed = 0
  const check = async (input, tag) => {
    const left = await invoke(reference, structuredClone(input))
    const right = await invoke(subject, structuredClone(input))
    assert.deepStrictEqual(right, left, tag + ' ' + JSON.stringify(input) + '\n' +
      JSON.stringify({ left, right }))
    count++
    if (left.result.name) {
      failed++
    }
  }
  for (const item of trials) {
    await check(item, 'disk-' + count)
  }
  for (const invalid of [undefined, null]) {
    await check(invalid, 'no-options')
  }
  const pkg = { name: 'early', funding: { url: 'https://example.invalid/fund' } }
  const child = { package: pkg }
  const tree = { name: 'memo', edgesOut: new Map([['early', { to: child }]]) }
  for (const countOnly of [true, false]) {
    await check({ path: './missing', countOnly, actualTree: tree }, 'memoized')
    const result = await subject.read({ actualTree: Promise.resolve(tree), countOnly })
    assert.equal(result.length, 1)
    if (!countOnly) {
      assert.equal(result.dependencies.early.funding, pkg.funding)
    }
  }
  const jobs = inputs.map(x => subject.read(structuredClone(x)))
  const results = await Promise.all(jobs)
  assert.equal(jobs.length, 12)
  for (let i = 0; i < results.length; ++i) {
    assert.notEqual(results[i], results[i + 1])
    const serial = await subject.read(inputs[i])
    const concurrent = results[i]
    const symbols = Object.getOwnPropertySymbols(concurrent.dependencies || {})
    if (symbols.length) {
      // Each read, including the reference implementation, creates its own
      // trailingDependencies symbol. Check freshness and all sharing edges.
      const other = Object.getOwnPropertySymbols(serial.dependencies)
      assert.equal(symbols.length, 1)
      assert.equal(other.length, 1)
      assert.equal(symbols[0].description, 'trailingDependencies')
      assert.notEqual(symbols[0], other[0])
    } else {
      assert.deepStrictEqual(concurrent, serial)
    }
    assert.deepStrictEqual(capture(concurrent), capture(serial))
  }
  await assert.rejects(subject.read({ path: custom }), { code: 'ENOTSUP' })
  process.stdout.write(JSON.stringify({ count, failed, concurrent: jobs.length }))
}

main().catch(error => {
  console.error(error)
  process.exitCode = 1
})
