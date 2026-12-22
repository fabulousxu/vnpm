'use strict'

const Module = require('node:module')
const { appendFileSync } = require('node:fs')
const { resolve, relative, dirname, sep } = require('node:path')

module.exports = ({ tests, workspace, entries, evidence }) => {
  const file = process.argv[1] && resolve(process.argv[1])
  if (!tests.some(t => file === resolve(workspace, t))) {
    return
  }
  const base = resolve(dirname(entries['lib/index.js']), '../..')
  const known = new Map(Object.entries(entries).map(([k, v]) => [v, k]))
  const find = Module._resolveFilename
  Module._resolveFilename = function (request, parent, ...rest) {
    if (parent?.filename === file) {
      if (request === 'ci-info') {
        return resolve(base, 'config-ci.cjs')
      }
      if (request.startsWith('.')) {
        const original = find.call(this, request, parent, ...rest)
        return entries[relative(workspace, original)] || original
      }
    }
    return find.call(this, request, parent, ...rest)
  }

  const open = Module.prototype.load
  Module.prototype.load = function (adapter) {
    if (adapter.startsWith(resolve(workspace, 'lib') + sep)) {
      throw new Error('Unexpected reference config import: ' + adapter)
    }
    const result = open.call(this, adapter)
    if (this.parent?.filename === file && known.has(adapter)) {
      const test = relative(workspace, file)
      appendFileSync(evidence, JSON.stringify({ test, request: known.get(adapter), adapter }) + '\n')
    }
    return result
  }
}
