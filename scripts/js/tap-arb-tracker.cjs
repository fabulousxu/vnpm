'use strict'
const t = require('tap')
const Tracker = require('../vnpm-adapter/workspaces/arborist/lib/tracker.js')(class {})

t.test('progress events and section keys', t => {
  const events = []
  const receive = (key, { name, value, total, done }) => events.push([key, name, value, total, done])
  process.on('progress', receive)
  t.teardown(() => process.off('progress', receive))
  const job = new Tracker()
  job.addTracker('one')
  job.addTracker('one', 'display', 'id')
  job.addTracker('one', 'again', 'id')
  job.finishTracker('one', 'absent')
  job.finishTracker('one', 'display', 'id')
  job.finishTracker('one')
  t.strictSame(events, [
    ['one', 'one', 0, 101, false], ['one', 'one', 1, 101, false],
    ['one:display', 'one:display', 100, 100, true], ['one', 'one', 101, 101, true],
  ])
  job.addTracker('one')
  job.addTracker('one', 'left')
  job.finishTracker('one')
  t.equal(events.length, 6)
  t.strictSame(events[5], ['one', 'one', 101, 101, true])
  t.throws(() => job.finishTracker(null), { message: "Tracker can't be null or undefined" })
  t.throws(() => job.addTracker(''), { message: 'proggy: Tracker needs a name' })
  t.throws(() => job.finishTracker('missing', 'x'), TypeError)
  t.end()
})
