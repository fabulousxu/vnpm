'use strict'

// Adapt libtap's mock keys only for the selected original entry. The
// constructor still loads through libtap's own MockedModule and cache.
// The candidate has separate readers for manifests and for unpacking.
const { AsyncLocalStorage } = require('node:async_hooks')
const { appendFileSync, readlinkSync, lstatSync } = require('node:fs')
const promises = require('node:fs/promises')
const { resolve } = require('node:path')
const { createRequire } = require('node:module')

module.exports = (Mock, entry, root, log, forward) => {
  const get = Mock.get
  const original = createRequire(entry)
  const file = name => resolve(root, name + '.cjs')
  const write = row => appendFileSync(log, JSON.stringify([entry, ...row]) + '\n')
  let number = 0
  let attempt = 0
  // mkdir uses an open parent descriptor. Keep its identity and that
  // of the resulting directory until the promise settles, including on
  // EEXIST. Never replace the arguments passed to a reify mock.
  const observeCreation = (id, path, match, project) => {
    const key = ++attempt
    const logical = resolve(readlinkSync(match[1]), match[2])
    if (!logical.startsWith(project + '/')) {
      throw new Error('Unexpected reify directory: ' + logical)
    }
    write(['start', id, key, logical.slice(project.length)])
    return error => {
      if (error && !(error.syscall === 'mkdir' && error.path === path && error.code === 'EEXIST')) {
        write(['fault', id, key, error.code || error.message])
        return
      }
      const result = lstatSync(path, { bigint: true })
      if (!result.isDirectory()) {
        throw new Error('Unexpected mkdir result at ' + logical)
      }
      write(['directory', id, key, !error, String(result.dev), String(result.ino)])
    }
  }
  const expected = new Set()
  const scope = new AsyncLocalStorage()
  let facade
  // A wrapper supplied by the test may delegate the same request to
  // pacote.extract. In that case use the real candidate implementation.
  // Other fixture helpers (e.g. tarball generation) retain their exports.
  const fixture = () => {
    write(['fixture'])
    facade ??= {
      ...original(original.resolve('pacote')),
      extract (spec, path, opts) {
        const current = scope.getStore()
        if (!current || current.used || current.spec !== spec || current.path !== path || current.opts !== opts) {
          throw new Error('Unexpected delegated extraction')
        }
        current.used = true
        write(['forward', current.id])
        return require(file('arb-reify-extract'))(current.arb, spec, path, opts)
      },
    }
    return facade
  }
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
      const methods = forward ? ['lstat', 'rm', 'mkdir', 'rename'] : ['lstat', 'rm']
      for (const method of methods) {
        if (!io[method] || io[method] === promises[method]) {
          continue
        }
        shim[method] = async (path, ...args) => {
          const match = typeof path === 'string' && /^(\/proc\/self\/fd\/\d+)\/([^/]+)$/.exec(path)
          if (!forward && match) {
            const logical = resolve(readlinkSync(match[1]), match[2])
            if (!logical.startsWith(project + '/')) {
              throw new Error('Mock directory outside test workspace: ' + logical)
            }
            path = logical
            write(['descriptor', id, method])
          }
          const finish = forward && match && method === 'mkdir'
            ? observeCreation(id, path, match, project)
            : null
          // Let sibling walks already queued in this turn reach the same
          // missing component before handing mkdir to the worker pool.
          // The original mock and the filesystem still decide every outcome.
          if (finish) {
            await new Promise(resolve => setImmediate(resolve))
          }
          let result
          try {
            result = await io[method](path, ...args)
          } catch (error) {
            finish?.(error)
            write(['io', id, method, error.code || error.message])
            throw error
          }
          finish?.()
          return result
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
      const archive = original(original.resolve('pacote'))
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
          if (forward) {
            const context = { id, arb, spec, path, opts, used: false }
            return scope.run(context, () => overrides.extract(spec, path, opts))
          }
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
  return { expected, fixture }
}
