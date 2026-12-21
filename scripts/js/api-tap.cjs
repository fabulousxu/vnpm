'use strict'

// Substitute a single public library import, only when requested by the
// original workspace test itself. npm and the TAP runner retain their own
// dependency graph, all assertions, and the workspace's coverage settings.
const Module = require('node:module')
const { appendFileSync } = require('node:fs')
const { resolve, relative, sep } = require('node:path')
const { workspace, entry, adapter, evidence } = JSON.parse(process.env.VNPM_API_TAP)
const test = resolve(workspace, 'test') + sep
const original = resolve(workspace, entry)
const load = Module._load
Module._load = function (request, parent, isMain) {
  if (parent?.filename?.startsWith(test) && request.startsWith('.') &&
      Module._resolveFilename(request, parent, isMain) === original) {
    const exported = load.call(this, adapter, parent, isMain)
    const marker = { test: relative(workspace, parent.filename), request, adapter }
    appendFileSync(evidence, JSON.stringify(marker) + '\n')
    return exported
  }
  return load.call(this, request, parent, isMain)
}
