'use strict'

// Upstream's setup fixture creates each t.mock from its own Module.
// Redirect only the concrete targets and mock keys requested by those
// callers. Regular requires of the reference Arborist and run-script in
// the tests must remain intact.
const Module = require('node:module')
const { resolve, relative, dirname } = require('node:path')
const { appendFileSync } = require('node:fs')

module.exports = ({ workspace, entries, tests, evidence }) => {
  const file = process.argv[1] && resolve(process.argv[1])
  if (!tests.some(t => resolve(workspace, t) === file)) {
    return
  }
  const setup = resolve(workspace, 'test/fixtures/setup.js')
  const shared = resolve(dirname(entries['../lib/index.js']), '../..')
  const local = key => resolve(shared, key)
  const test = relative(workspace, file)
  const injected = new Map([
    ['ci-info', local('exec-ci.cjs')],
    ['../lib/no-tty.js', local('libnpmexec/lib/no-tty.js')],
    ['../lib/is-windows.js', local('libnpmexec/lib/is-windows.js')],
    ['signal-exit', local('exec-io.cjs')],
  ])
  const fixture = new Map([
    ['../../lib/index.js', entries['../lib/index.js']],
    ['../../../lib/index.js', entries['../lib/index.js']],
    ['../../lib/run-script', local('libnpmexec/lib/run-script.js')],
    ['../../lib/no-tty.js', local('libnpmexec/lib/no-tty.js')],
    ['@npmcli/arborist', local('exec-arborist.cjs')],
    ['ci-info', local('exec-ci.cjs')],
    ['read', local('exec-reader.cjs')],
    ['proc-log', local('exec-log.cjs')],
  ])
  const known = new Map(Object.entries(entries).map(([key, value]) => [value, key]))
  const find = Module._resolveFilename
  const load = Module._load
  // The run-script test separately requires the original child runner
  // before supplying it to a mocked callback with explicit stdio.
  Module._load = function (request, parent, ...rest) {
    if (parent?.filename === file && request === '@npmcli/run-script') {
      return load.call(this, find.call(this, request, parent), parent, ...rest)
    }
    return load.call(this, request, parent, ...rest)
  }
  Module._resolveFilename = function (request, parent, ...rest) {
    // The prompt defaults test chdirs into its fixture. libtap's
    // callerTestRef is absent for that relative request.
    if (!parent && test === 'test/prompt.js' && request === '../../../lib/index.js') {
      return entries['../lib/index.js']
    }
    if (parent?.filename === setup && fixture.has(request)) {
      return fixture.get(request)
    }
    if (parent?.filename === file) {
      if (test === 'test/run-script.js' && request === '@npmcli/run-script') {
        return local('run-script.cjs')
      }
      if (injected.has(request)) {
        return injected.get(request)
      }
      if (Object.hasOwn(entries, request)) {
        return entries[request]
      }
    }
    return find.call(this, request, parent, ...rest)
  }
  const open = Module.prototype.load
  Module.prototype.load = function (adapter) {
    if (adapter.startsWith(resolve(workspace, 'lib') + '/')) {
      throw new Error('Unexpected reference libnpmexec import: ' + adapter)
    }
    const result = open.call(this, adapter)
    const caller = this.parent?.filename
    if (known.has(adapter) && (caller === setup || caller === file ||
      !caller && test === 'test/prompt.js' && adapter === entries['../lib/index.js'])) {
      appendFileSync(evidence, JSON.stringify({ test, request: known.get(adapter), adapter }) + '\n')
    }
    return result
  }
}
