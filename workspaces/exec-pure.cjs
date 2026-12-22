'use strict'

const { callSync: single, scoped } = require('./bridge.cjs')
const { exec } = require('./arb-client.cjs')
const calls = require('./calls.cjs')

// A helper can be called directly outside a public exec invocation.
// Only share the worker while a library call owns the lease.
let active = 0
const invoke = async fn => {
  active++
  try {
    return await calls.invoke(fn)
  } finally {
    if (!--active) {
      exec.close()
    }
  }
}
const callSync = (method, args) =>
  (active && scoped.getStore() ? exec.call : single)(method, args)

module.exports = { invoke, callSync }
