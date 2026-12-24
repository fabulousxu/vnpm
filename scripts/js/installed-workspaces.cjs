'use strict'

// Run the same project with either the pinned reference or an installed
// archive. Resolve package subpaths from the consumer, outside the checkout.
const assert = require('node:assert/strict')
const { createRequire } = require('node:module')
const { resolve } = require('node:path')
const fs = require('node:fs')
const [kind, root] = process.argv.slice(2)
assert(['reference', 'installed'].includes(kind))
const installed = kind === 'installed'
const consumer = createRequire(resolve(root, '../../consumer.cjs'))
const load = name => {
  const folder = resolve(root, 'workspaces', name)
  if (installed) {
    const key = 'vnpm/workspaces/' + name
    assert.equal(consumer.resolve(key), require.resolve(folder))
    assert.equal(consumer(key), require(folder))
    return consumer(key)
  }
  return require(folder)
}

const main = async () => {
  const names = fs.readdirSync(resolve(root, 'workspaces'), { withFileTypes: true })
    .filter(entry => entry.isDirectory()).map(entry => entry.name).sort()
  assert.equal(names.length, 12)
  for (const name of names) {
    assert(load(name))
  }
  if (installed) {
    assert.equal(require(resolve(root, 'workspaces/bridge.cjs')).binary, resolve(root, 'bin/vnpm-api'))
    assert.equal(require(resolve(root, 'workspaces/runtime-root.cjs')), root)
    assert(!fs.existsSync(resolve(root, '.lake')))
    assert.throws(() => consumer('vnpm'), { message: 'The programmatic API was removed in npm v8.0.0' })
  }

  const Arborist = load('arborist')
  const options = { Arborist, path: process.cwd(), offline: true, ignoreScripts: true, audit: false }
  const tree = await new Arborist(options).loadActual()
  const edge = tree.edgesOut.get('leaf')
  assert.equal(edge.to.location, 'node_modules/leaf')
  assert.equal(edge.to.edgesIn.has(edge), true)
  const fund = load('libnpmfund')
  const funding = fund.normalizeFunding(['https://example.invalid/one', { url: 'https://example.invalid/two' }])
  assert.equal(fund.isValidFunding(funding), true)
  assert.equal(fund.isValidFunding({ url: 'missing' }), false)

  const Config = load('config')
  const defs = require(resolve(root, 'workspaces/config/lib/definitions'))
  const config = new Config({
    ...defs, npmPath: root, cwd: process.cwd(), env: { HOME: process.env.HOME },
    argv: ['node', 'npm', '--color=false', '--fetch-retries=3'], excludeNpmCwd: false,
  })
  await config.load()
  assert.equal(config.get('npm-version'), require(resolve(root, 'package.json')).version)
  assert.equal(config.get('fetch-retries'), 3)
  assert.equal(config.get('color'), false)

  const version = await load('libnpmversion')('minor', {
    path: resolve('after'), gitTagVersion: false, ignoreScripts: true,
  })
  assert.equal(version, '1.1.0')
  const pack = await load('libnpmpack')('file:' + resolve('after'), { ...options, dryRun: true })
  assert(Buffer.isBuffer(pack) && pack.length > 0)
  const diff = load('libnpmdiff')
  await assert.rejects(diff(['file:after'], options), { code: 'EDIFFARGS' })
  const patch = await diff(['file:' + resolve('before'), 'file:' + resolve('after')], options)
  assert(patch.includes('index.js') && patch.includes('1.1.0'))
  if (installed) {
    for (const file of Object.keys(require.cache)) {
      assert(file === __filename || file.startsWith(root + '/'), 'Unexpected external dependency ' + file)
    }
  }
  process.stdout.write(JSON.stringify({
    names, location: edge.to.location, valid: edge.valid, funding,
    retries: config.get('fetch-retries'), version, pack: pack.toString('base64'), patch,
  }))
}

main().catch(error => {
  console.error(error)
  process.exitCode = 1
})
