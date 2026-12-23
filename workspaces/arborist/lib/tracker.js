'use strict'

const { call } = require('../../arb-client.cjs')
const step = (...args) => call('arb.tracker', args)
const initial = call('arb.tracker', null)

// Entries are private to an instance. Event listeners observe the updated
// counts, and may call back into the instance before deletion.
const create = (entries, key, name) => {
  let [value, total] = initial
  const update = op => {
    let done
    ;[value, total, done] = step(op, value, total)
    process.emit('progress', name, { name, key: name, value, total, done })
    if (done) {
      entries.delete(key)
    }
  }
  entries.set(key, { update, finish: () => update('finish') })
}

module.exports = Parent => class Tracker extends Parent {
  #progress = new Map()

  addTracker (section, subsection = null, key = null) {
    this.#apply(true, section, subsection, key)
  }

  finishTracker (section, subsection = null, key = null) {
    this.#apply(false, section, subsection, key)
  }

  #apply (adding, section, sub, key) {
    if (section == null) {
      return step('absent')
    }
    key ??= sub
    const entries = this.#progress
    const parent = entries.has(section)
    const present = entries.has(`${section}:${key}`)
    const action = step('step', adding, parent, sub !== null, present, !!section)
    switch (action) {
      case 'begin':
        return create(entries, section, section)
      case 'child':
        entries.get(section).update('extend')
        return create(entries, `${section}:${key}`, `${section}:${sub}`)
      case 'skip':
        return
      case 'advance':
        entries.get(section).update('advance')
        return entries.get(`${section}:${key}`).finish()
      case 'finish':
        // The original iterates live keys and passes a complete key as
        // the next subsection. Keep that second lookup and its effects.
        for (const key of entries.keys()) {
          if (key.match(new RegExp(section + ':'))) {
            this.finishTracker(section, key)
          }
        }
        return entries.get(section).finish()
      default:
        return step('error', `${section}`, action)
    }
  }
}
