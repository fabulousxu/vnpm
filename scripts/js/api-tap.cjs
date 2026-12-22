'use strict'

// Only route imports made by the specified upstream test files. When a test
// uses require-inject, its own cache substitutions must resolve to the same
// files as the adapter's require calls. Leave the TAP and npm graphs alone.
const Module = require('node:module')
const { appendFileSync } = require('node:fs')
const { resolve, relative, sep } = require('node:path')
const { workspace, entries, tests, mocks, evidence, tarball } = JSON.parse(process.env.VNPM_API_TAP)
const testFiles = new Set(tests.map(file => resolve(workspace, file)))
const originals = new Map()
const imported = new Map()
for (const [request, adapter] of Object.entries(entries)) {
  originals.set(resolve(workspace, 'test', request), adapter)
  imported.set(adapter, request)
}

if (process.argv[1] && testFiles.has(resolve(process.argv[1])) && Object.keys(mocks).length) {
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
if (tarball && process.argv[1] && relative(workspace, resolve(process.argv[1])).startsWith('test/vnpm-')) {
  require(resolve(workspace, '../../scripts/disable-agent-for-tests.js'))
}
const load = Module._load
Module._load = function (request, parent, isMain) {
  if (testFiles.has(parent?.filename)) {
    // Only tarball.js replaces pacote.tarball on the shared object.
    // untar.js reads the fixtures with the unmodified reference pacote.
    if (tarball && request === 'pacote' && parent.filename === resolve(workspace, 'test/tarball.js')) {
      const dependency = load.call(this, tarball, parent, isMain)
      const marker = { test: relative(workspace, parent.filename), request, adapter: tarball }
      appendFileSync(evidence, JSON.stringify(marker) + '\n')
      return dependency
    }
    const id = request.startsWith('.') ? Module._resolveFilename(request, parent, isMain) : request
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
