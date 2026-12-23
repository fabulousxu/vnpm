'use strict'

const { call, scoped } = require('./bridge.cjs')
const { open } = require('./calls.cjs')

// One lazy, ordered channel per tree. The worker for synchronous graph
// decisions stays independent. A callback retained by the caller may
// outlive the builder, at which point it must not reuse the closed pipe.
module.exports = async build => {
  let client
  let closed = false
  const dispatch = (method, args) => {
    if (closed) {
      return scoped.exit(call, method, args)
    }
    client ??= open()
    return client.call(method, args)
  }
  try {
    return await scoped.run(dispatch, build)
  } finally {
    closed = true
    if (client) {
      await client.close()
    }
  }
}
