'use strict'

// Only used in the extra TAP files. Stubs replace a dependency during
// synchronous module loading and are removed before running assertions.
const { resolve } = require('node:path')
const root = resolve(__dirname, '../../vnpm-adapter/workspaces')
const inject = (target, replacements) => {
  const file = require.resolve(resolve(root, target))
  const previous = require.cache[file]
  const undo = []
  try {
    delete require.cache[file]
    for (const [key, patch] of Object.entries(replacements)) {
      if (key.startsWith('node:')) {
        const module = require(key)
        for (const [field, value] of Object.entries(patch)) {
          const saved = module[field]
          undo.push(() => { module[field] = saved })
          module[field] = value
        }
      } else {
        const id = require.resolve(resolve(root, key))
        const dep = require(id)
        const cache = require.cache[id]
        undo.push(() => { cache.exports = dep })
        cache.exports = typeof patch === 'function' ? patch : { ...dep, ...patch }
      }
    }
    return require(file)
  } finally {
    for (const restore of undo.reverse()) {
      restore()
    }
    if (previous) {
      require.cache[file] = previous
    } else {
      delete require.cache[file]
    }
  }
}

module.exports = inject
