'use strict'

const { call: callSync } = require('./config-client.cjs')
const { save, filters, effects } = callSync('config.selection', null)

const apply = (flat, [tests, fallback]) => {
  let edit = fallback
  for (const [when, value] of tests) {
    if (flat.saveType === when) {
      edit = value
      break
    }
  }
  if (edit === false) {
    delete flat.saveType
  } else if (edit !== null) {
    flat.saveType = edit
  }
}

const tests = {
  truthy: Boolean,
  prod: v => /^prod(uction)?$/.test(v),
  dev: v => /^dev/.test(v),
  no: v => v === false,
  yes: v => v === true,
}

const select = obj => {
  const include = obj.include || []
  const omit = obj.omit || []
  for (const [name, conditions] of filters) {
    for (const [key, check, add] of conditions) {
      if (tests[check](obj[key])) {
        if (add) {
          include.push(name)
        } else {
          omit.push(name)
        }
        break
      }
    }
  }
  obj.omit = Array.from(new Set(omit)).filter(name => !include.includes(name))
  obj.include = Array.from(new Set(include))
  if (obj.omit.includes('dev')) {
    process.env.NODE_ENV = 'production'
  }
  return obj.omit
}

// Only the selected actions touch the host. A falsy operand can be the
// value to assign, so preserve the observation without a second read.
const execute = (blocks, defs, copy, key, input, flat) => {
  const scope = { input, flat }
  for (const [guard, yes, no] of blocks) {
    let seen
    let actions = yes
    if (guard !== null) {
      const [from, name, expected] = guard
      seen = scope[from][name ?? key]
      if (expected === null ? !seen : seen !== expected) {
        actions = no
      }
    }
    for (const [to, name, operand] of actions) {
      if (to === 'copy') {
        copy(name ?? key, input, flat)
      } else if (to === 'delegate') {
        defs[name].flatten(name, input, flat)
      } else if (Array.isArray(operand)) {
        const [from, field, negate] = operand
        const value = scope[from][field]
        scope[to][name] = negate ? !value : value
      } else {
        scope[to][name] = operand === null ? seen : operand
      }
    }
  }
}

const bind = (name, defs, copy) => {
  if (Object.hasOwn(save, name)) {
    return { flatten (key, obj, flat) { apply(flat, save[name][+!!obj[key]]) } }.flatten
  }
  if (name === 'omit') {
    return { flatten (key, obj, flat) { flat.omit = select(obj) } }.flatten
  }
  if (Object.hasOwn(effects, name)) {
    return { flatten (key, obj, flat) { execute(effects[name], defs, copy, key, obj, flat) } }.flatten
  }
}

module.exports = { bind }
