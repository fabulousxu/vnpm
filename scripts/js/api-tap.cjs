'use strict'

// Only route imports made by the specified upstream test files. When a test
// uses require-inject, its own cache substitutions must resolve to the same
// files as the adapter's require calls. Leave the TAP and npm graphs alone.
const Module = require('node:module')
const { appendFileSync } = require('node:fs')
const { resolve, relative, sep } = require('node:path')
const { workspace, entries, tests, mocks, evidence } = JSON.parse(process.env.VNPM_API_TAP)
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
const load = Module._load
Module._load = function (request, parent, isMain) {
  if (testFiles.has(parent?.filename)) {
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
