'use strict'

const t = require('tap')
const inject = require('./fixtures/vnpm-inject.cjs')

t.test('Git selection is retained only on the inspected manifest', async t => {
  const url = 'git+https://example.invalid/repo.git#'
  const resolved = url + '1'.repeat(40)
  const network = { ca: '', shallow: false, retry: { fetchRetries: 0 } }
  const fetch = inject('diff-fetch.cjs', {
    'pack-git.cjs': {
      manifest: async () => ({ pkg: { name: 'p', version: '1.0.0' }, resolved, hint: 'main', transport: network }),
    },
  })
  const actual = await fetch.manifest(url + 'main', { allowGit: 'all' })
  t.strictSame(fetch.inspectedGit(actual), [resolved, 'main', network])
  t.equal(fetch.inspectedGit({ ...actual }), undefined)
  t.equal(fetch.inspectedGit({ get _resolved () { throw new Error('unexpected field read') } }), undefined)
  const path = t.testdir({ 'package.json': JSON.stringify({ name: 'p', _resolved: resolved }) })
  t.equal(fetch.inspectedGit(await fetch.manifest(path, {})), undefined)
})

t.test('object-store and archive inspections remain distinct', async t => {
  const repository = 'git+https://example.invalid/repo.git#'
  const resolved = repository + '2'.repeat(40)
  const transport = { shallow: true, ca: '', retry: {} }
  for (const [fields, selection] of [
    [{ pin: null }, [resolved, null, null]],
    [{ pin: null, hint: 'topic', transport }, [resolved, 'topic', transport]],
    [{ pin: ['archive'] }, undefined],
    [{ pin: ['archive'], transport }, undefined],
    [{}, undefined],
  ]) {
    const fetch = inject('diff-fetch.cjs', {
      'pack-git.cjs': {
        manifest: async () => ({ pkg: { name: 'p', version: '1.0.0' }, resolved, ...fields }),
      },
    })
    const pkg = await fetch.manifest(repository + 'topic', { allowGit: 'all' })
    t.strictSame(fetch.inspectedGit(pkg), selection)
    t.equal(fetch.inspectedGit(Object.create(pkg)), undefined)
    t.equal(fetch.inspectedGit({ ...pkg, ...fields }), undefined)
  }
})
