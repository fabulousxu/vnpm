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
