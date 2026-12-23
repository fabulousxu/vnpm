'use strict'

// Only route imports made by the specified upstream test files. When a test
// uses require-inject, its own cache substitutions must resolve to the same
// files as the adapter's require calls. Leave the TAP and npm graphs alone.
const Module = require('node:module')
const { appendFileSync } = require('node:fs')
const { resolve, relative, sep } = require('node:path')
const config = JSON.parse(process.env.VNPM_API_TAP)
const { workspace, entries, tests, mocks, evidence, tarball, publish, exec } = config
const testFiles = new Set(tests.map(file => resolve(workspace, file)))
const originals = new Map()
const imported = new Map()
for (const [request, adapter] of Object.entries(entries)) {
  originals.set(resolve(workspace, 'test', request), adapter)
  imported.set(adapter, request)
}

// libtap creates its own Module subclass for each t.mock() call. Keep
// the real mock resolver and serve the same mapped paths to its cache.
const mirror = config.arborist?.some(t => process.argv[1] && resolve(process.argv[1]) === resolve(workspace, t))
let archiveForTest
const publicTest = config.publicTests && process.argv[1] && relative(workspace, resolve(process.argv[1]))
if (config.publicTests?.includes(publicTest)) {
  const entry = resolve(process.argv[1])
  const open = Module.prototype.load
  Module.prototype.load = function (file) {
    if (file.startsWith(resolve(workspace, 'lib') + sep)) {
      throw new Error('Unexpected reference Arborist import: ' + file)
    }
    if (file === entry) {
      appendFileSync(config.publicLog, JSON.stringify([process.pid, publicTest]) + '\n')
    }
    return open.call(this, file)
  }
} else if (mirror) {
  const entry = resolve(process.argv[1])
  const snapshot = config.snapshots[entry]
  // libtap records mocks by resolved filename. Map the upstream fixture
  // key to the same file the live adapter imports, only for its test.
  const find = Module._resolveFilename
  Module._resolveFilename = function (request, parent, ...rest) {
    if (parent?.filename === entry && Object.hasOwn(config.arboristMocks, request)) {
      return config.arboristMocks[request]
    }
    return find.call(this, request, parent, ...rest)
  }
  const open = Module.prototype.load
  Module.prototype.load = function (file) {
    if (file.startsWith(resolve(workspace, 'lib') + sep)) {
      throw new Error('Unexpected reference Arborist import: ' + file)
    }
    // libtap uses argv[1] for both the snapshot path and the names of
    // individual assertions. Preserve the original entry name while loading
    // byte-identical test code with imports relative to its mirrored path.
    if (snapshot && file === entry) {
      process.argv[1] = snapshot[0]
    }
    const result = open.call(this, file)
    if (snapshot && file === snapshot[1]) {
      appendFileSync(config.snapshotLog, JSON.stringify(snapshot) + '\n')
    }
    // libtap can load the mirrored target without a cached parent after chdir.
    const parent = this.parent?.filename ??
      (this.constructor.name === 'MockedModule' ? entry : undefined)
    if (testFiles.has(parent) && imported.has(file)) {
      appendFileSync(evidence, JSON.stringify({
        test: relative(workspace, parent), request: imported.get(file), adapter: file,
      }) + '\n')
    }
    return result
  }
} else if (config.arborist && process.argv[1] &&
    (config.snapshots[resolve(process.argv[1])] || config.directTests?.includes(publicTest))) {
  // A direct test can keep its real fixture directory. The _load hook below
  // routes its imports. Verify snapshot reads and reject any fallback loader.
  const entry = resolve(process.argv[1])
  const snapshot = config.snapshots[entry]
  const mocked = config.directMocks[entry] || []
  const aliases = config.directAliases?.[entry] || {}
  const archive = config.archiveMocks?.[entry]
  let installed
  const find = Module._resolveFilename
  Module._resolveFilename = function (request, parent, ...rest) {
    // libtap resolves every mock key against the calling test. Use
    // the path of the equivalent dependency in the candidate module.
    if (parent?.filename === entry && Object.hasOwn(aliases, request)) {
      const target = aliases[request]
      if (!mocked.includes(target)) {
        throw new Error('Unexpected Arborist mock alias ' + request)
      }
      appendFileSync(config.directMockLog, JSON.stringify([entry, target]) + '\n')
      return target
    }
    const id = find.call(this, request, parent, ...rest)
    if (parent?.filename === entry && originals.has(id)) {
      const target = originals.get(id)
      if (mocked.includes(target)) {
        appendFileSync(config.directMockLog, JSON.stringify([entry, target]) + '\n')
      }
      return target
    }
    return id
  }
  const open = Module.prototype.load
  Module.prototype.load = function (file) {
    if (file.startsWith(resolve(workspace, 'lib') + sep)) {
      throw new Error('Unexpected reference Arborist import: ' + file)
    }
    if (snapshot && file === entry && snapshot[0] !== entry) {
      appendFileSync(config.consumerPids, JSON.stringify([process.pid, relative(workspace, entry)]) + '\n')
      process.argv[1] = snapshot[0]
    }
    const fromMock = this.constructor.name === 'MockedModule'
    if (fromMock && (mocked.includes(file) || installed?.has(file))) {
      throw new Error('Unapplied Arborist mock: ' + file)
    }
    const result = open.call(this, file)
    if (archive && file === resolve(workspace, '../../node_modules/libtap/lib/mock.js')) {
      const forward = config.forwardArchives?.includes(entry)
      const adapter = require('./arb-tap-mocks.cjs')(this.exports, entry, archive, config.archiveLog, forward)
      installed = adapter.expected
      if (forward) {
        archiveForTest = adapter.fixture
      }
    }
    if (fromMock && this.parent?.filename === entry && imported.has(file)) {
      appendFileSync(evidence, JSON.stringify({
        test: relative(workspace, entry), request: imported.get(file), adapter: file,
      }) + '\n')
    }
    if (snapshot && file === snapshot[1]) {
      appendFileSync(config.snapshotLog, JSON.stringify(snapshot) + '\n')
    }
    return result
  }
} else if (config.config) {
  require('./config-tap.cjs')(config)
} else if (exec) {
  require('./exec-tap.cjs')(config)
} else if (publish && process.argv[1] && testFiles.has(resolve(process.argv[1]))) {
  const find = Module._resolveFilename
  Module._resolveFilename = function (request, parent, ...rest) {
    if (testFiles.has(parent?.filename)) {
      if (Object.hasOwn(entries, request)) {
        return entries[request]
      }
      if (Object.hasOwn(mocks, request)) {
        return mocks[request]
      }
    }
    return find.call(this, request, parent, ...rest)
  }
  const open = Module.prototype.load
  Module.prototype.load = function (file) {
    const result = open.call(this, file)
    const test = this.parent?.filename
    if (testFiles.has(test) && imported.has(file)) {
      appendFileSync(evidence, JSON.stringify({
        test: relative(workspace, test), request: imported.get(file), adapter: file,
      }) + '\n')
    }
    return result
  }
} else if (process.argv[1] && testFiles.has(resolve(process.argv[1])) && Object.keys(mocks).length) {
  const find = Module._resolveFilename
  Module._resolveFilename = function (request, parent, ...rest) {
    if (parent?.filename?.endsWith(sep + 'require-inject' + sep + 'index.js')) {
      if (originals.has(request)) {
        return originals.get(request)
      }
      if (Object.hasOwn(mocks, request)) {
        return mocks[request]
      }
    }
    return find.call(this, request, parent, ...rest)
  }
}
// These supplemental mocks run under the same nock setup as libnpmpack.
// The five upstream diff tests retain their original Node agent.
if ((tarball || exec) && process.argv[1] && relative(workspace, resolve(process.argv[1])).startsWith('test/vnpm-')) {
  require(resolve(workspace, '../../scripts/disable-agent-for-tests.js'))
}
const load = Module._load
Module._load = function (request, parent, isMain) {
  if (archiveForTest && request === 'pacote' && parent?.filename === resolve(process.argv[1])) {
    return archiveForTest()
  }
  // The mock registry takes the package constructor as a tarball option.
  // Route that one fixture import too and attest to the export identity.
  const registryTest = config.registryTests?.includes(publicTest)
  if ((registryTest || config.publicTests?.includes(publicTest)) && request === '@npmcli/arborist' &&
      parent?.filename === resolve(workspace, '../../mock-registry/lib/index.js')) {
    const adapter = entries['../lib/index.js']
    const exported = load.call(this, adapter, parent, isMain)
    if (Module._cache[adapter]?.exports !== exported) {
      throw new Error('Unexpected mock registry constructor')
    }
    if (registryTest) {
      appendFileSync(config.registryLog, JSON.stringify([publicTest, adapter]) + '\n')
    }
    appendFileSync(evidence, JSON.stringify({
      test: relative(workspace, parent.filename), request, adapter,
    }) + '\n')
    return exported
  }
  // Direct requires in a mirrored test can hit a transitive dependency
  // already loaded by an earlier import. Module.prototype.load observes
  // cold loads and t.mock, so separately verify the warm export identity.
  if (mirror && testFiles.has(parent?.filename) && request.startsWith('.')) {
    const adapter = Module._resolveFilename(request, parent, isMain)
    const cached = Module._cache[adapter]
    if (imported.has(adapter) && cached?.loaded) {
      const exported = load.call(this, request, parent, isMain)
      if (exported !== cached.exports) {
        throw new Error('Unexpected cached export for ' + adapter)
      }
      appendFileSync(evidence, JSON.stringify({
        test: relative(workspace, parent.filename), request: imported.get(adapter), adapter,
      }) + '\n')
      return exported
    }
  }
  if (!mirror && !config.config && !exec && !publish && testFiles.has(parent?.filename)) {
    // Only tarball.js replaces pacote.tarball on the shared object.
    // untar.js reads the fixtures with the unmodified reference pacote.
    if (tarball && request === 'pacote' && parent.filename === resolve(workspace, 'test/tarball.js')) {
      const dependency = load.call(this, tarball, parent, isMain)
      const marker = { test: relative(workspace, parent.filename), request, adapter: tarball }
      appendFileSync(evidence, JSON.stringify(marker) + '\n')
      return dependency
    }
    const id = request.startsWith('.') ? Module._resolveFilename(request, parent, isMain) : request
    if (config.treeLoads) {
      const test = relative(workspace, parent.filename)
      if (config.treeLoads[test] === id) {
        const loader = load.call(this, request, parent, isMain)
        if (Module._cache[id]?.exports !== loader) {
          throw new Error('Unexpected tree fixture export for ' + test)
        }
        appendFileSync(config.fixtureLog, JSON.stringify([test, id]) + '\n')
        return loader
      }
    }
    const adapter = originals.get(id) || id
    if (imported.has(adapter)) {
      const exported = load.call(this, adapter, parent, isMain)
      const marker = { test: relative(workspace, parent.filename), request: imported.get(adapter), adapter }
      appendFileSync(evidence, JSON.stringify(marker) + '\n')
      return exported
    }
  }
  return load.call(this, request, parent, isMain)
}
