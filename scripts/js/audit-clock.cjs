'use strict'

// Diagnostic only. Record the unmodified upstream time events on a
// separate run. Respect both the original clock and all other listeners.
const { writeFileSync } = require('node:fs')
const events = []
const selected = new Set(['bin:audit:script', 'audit', 'reify'])
process.on('time', (kind, name) => {
  if (selected.has(name)) {
    events.push([kind, name, process.hrtime.bigint().toString()])
  }
})
process.on('exit', () => writeFileSync('time-events.json', JSON.stringify(events), { flag: 'wx' }))
