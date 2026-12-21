'use strict'

// JS entry points keep Node as the foreground process. Load every dependency
// before spawning the native program: a global install may retire this tree.
const { constants } = require('node:os')

class ExitHandler {
  exit (status, signal, error) {
    if (error) {
      console.error('vnpm: ' + error.message)
      process.exitCode = 1
    } else if (signal) {
      process.exitCode = 128 + (constants.signals[signal] ?? 0)
      process.kill(process.pid, signal)
    } else {
      process.exitCode = status ?? 1
    }
  }
}

module.exports = ExitHandler
