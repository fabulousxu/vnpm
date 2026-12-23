'use strict'

const { call: callSync } = require('./config-client.cjs')
const { save, triggers, filters, strategy } = callSync('config.selection', null)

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

const bind = (name, defs, copy) => {
  if (triggers.includes(name)) {
    return { flatten (key, obj, flat) { defs.omit.flatten('omit', obj, flat) } }.flatten
  }
  if (Object.hasOwn(save, name)) {
    return { flatten (key, obj, flat) { apply(flat, save[name][+!!obj[key]]) } }.flatten
  }
  if (Object.hasOwn(strategy, name)) {
    return {
      flatten (key, obj, flat) {
        if (obj[key]) {
          obj['install-strategy'] = strategy[name]
          flat.installStrategy = strategy[name]
        }
      },
    }.flatten
  }
  switch (name) {
    case 'omit':
      return { flatten (key, obj, flat) { flat.omit = select(obj) } }.flatten
    case 'save-bundle':
      return {
        flatten (key, obj, flat) { flat.saveBundle = obj['save-bundle'] && !obj['save-peer'] },
      }.flatten
    case 'save-exact':
      return {
        flatten (key, obj, flat) { defs['save-prefix'].flatten('save-prefix', obj, flat) },
      }.flatten
    case 'save-prefix':
      return {
        flatten (key, obj, flat) {
          flat.savePrefix = obj['save-exact'] ? '' : obj['save-prefix']
          obj['save-prefix'] = flat.savePrefix
        },
      }.flatten
    case 'ignore-scripts':
      return {
        flatten (key, obj, flat) {
          flat.ignoreScripts = obj['ignore-scripts']
          if (obj['ignore-scripts']) {
            flat.ignoreExtension = true
          }
        },
      }.flatten
    case 'otp':
      return {
        flatten (key, obj, flat) {
          copy(key, obj, flat)
          if (obj.otp) {
            obj['auth-type'] = 'legacy'
            copy('auth-type', obj, flat)
          }
        },
      }.flatten
    case 'global':
    case 'location': {
      const flatten = (key, obj, flat) => {
        copy(key, obj, flat)
        if (flat.global) {
          flat.location = 'global'
        }
        if (name === 'location' && obj.location === 'global') {
          flat.global = true
        }
      }
      return flatten
    }
    case 'package-lock':
    case 'package-lock-only': {
      const flatten = (key, obj, flat) => {
        copy(key, obj, flat)
        if (flat.packageLockOnly) {
          flat.packageLock = true
        }
      }
      return flatten
    }
  }
}

module.exports = { bind }
