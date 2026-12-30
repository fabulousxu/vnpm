'use strict'

const { prepare, load } = require('./exec-actual.cjs')
const { run } = require('./exec-transport.cjs')
const { transaction } = require('./exec-install.cjs')
const { problem } = require('./bridge.cjs')

// Internal capability used by libnpmexec. This is not the public Arborist
// object model. Solve and strict review share one transaction and tree.
class ExecArborist {
  constructor (options) {
    this.options = options
    this.path = prepare(options)
  }

  loadActual () {
    return load(this.path, this.options)
  }

  async [transaction] (cache, add, owned, git) {
    if (this.path !== cache.path) {
      throw problem('EUNSAFECACHE', 'Install target differs from the leased npx directory')
    }
    await run('exec.reify', cache, add, this.options, owned, git)
  }
}

module.exports = ExecArborist
