'use strict'

// Adapt libtap's mock keys only for the selected original entry. The
// constructor still loads through libtap's own MockedModule and cache.
// The candidate has separate readers for manifests and for unpacking.
const { appendFileSync, readlinkSync } = require('node:fs')
const promises = require('node:fs/promises')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')

module.exports = (Mock, entry, root, log) => {
  const get = Mock.get
  const original = createRequire(entry)
  const file = name => resolve(root, name + '.cjs')
  const write = row => appendFileSync(log, JSON.stringify([entry, ...row]) + '\n')
  let number = 0
  const expected = new Set()
  Mock.get = function (parent, name, mocks) {
    if (parent !== entry || !name.startsWith('.')) {
      return get.apply(this, arguments)
    }
    const id = ++number
    const replacements = { ...mocks }
    const install = (target, value) => {
      if (Object.hasOwn(replacements, target)) {
        throw new Error('Duplicate test adapter ' + target)
      }
      replacements[target] = value
      expected.add(target)
    }
    write(['mock', id, name, Object.keys(mocks)])
    const io = mocks['node:fs/promises']
    if (io) {
      const shim = replacements['node:fs/promises'] = { ...io }
      // The original mock compares the logical slot using strict equality.
      // Only translate the final child of a currently open test directory.
      const project = resolve(entry, '../../..')
      for (const method of ['lstat', 'rm']) {
        if (!io[method] || io[method] === promises[method]) {
          continue
        }
        shim[method] = async (path, ...args) => {
          const match = typeof path === 'string' && /^(\/proc\/self\/fd\/\d+)\/([^/]+)$/.exec(path)
          if (match) {
            const logical = resolve(readlinkSync(match[1]), match[2])
            if (!logical.startsWith(project + '/')) {
              throw new Error('Mock directory outside test workspace: ' + logical)
            }
            path = logical
            write(['descriptor', id, method])
          }
          try {
            return await io[method](path, ...args)
          } catch (error) {
            write(['io', id, method, error.code])
            throw error
          }
        }
      }
    }
    if (mocks['@npmcli/run-script']) {
      const script = mocks['@npmcli/run-script']
      install(file('run-script'), (...args) => {
        write(['script', id, args[0].event])
        return script(...args)
      })
    }
    if (mocks.pacote) {
      const archive = original('pacote')
      const overrides = mocks.pacote
      if (overrides.manifest && overrides.manifest !== archive.manifest) {
        const target = file('arb-ideal-fetch')
        install(target, {
          ...require(target),
          manifest: (spec, opts) => {
            write(['manifest', id])
            return overrides.manifest(spec, opts)
          },
        })
      }
      if (overrides.extract && overrides.extract !== archive.extract) {
        install(file('arb-reify-extract'), (arb, spec, path, opts) => {
          write(['extract', id])
          return overrides.extract(spec, path, opts)
        })
      }
    }
    try {
      return get.call(this, parent, name, replacements)
    } finally {
      expected.clear()
    }
  }
  return expected
}
