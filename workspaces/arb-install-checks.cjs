'use strict'

const process = require('node:process')
const { readFileSync } = require('node:fs')
const { call } = require('./arb-client.cjs')
const step = (...args) => call('arb.installChecks', args)
const rules = call('arb.installChecks', null)
const atom = v => v ? typeof v === 'string' ? v : true : null

const requirement = (value, engines, key) => {
  if (!value || !engines[key]) {
    return null
  }
  const range = atom(engines[key])
  if (typeof value !== 'string') {
    const action = step('foreign', range)
    if (action === 'type') {
      throw new TypeError('Invalid version. Must be a string. Got type "' + typeof value + '".')
    }
    if (action === 'prerelease') {
      // With includePrerelease, reaching the wildcard requires a readable
      // prerelease list but never rejects based on its contents.
      void value.prerelease.length
      return null
    }
  }
  return range
}

const checkEngine = (target, npmVer, nodeVer, force = false) => {
  const eng = target.engines
  if (!eng) {
    return
  }
  const node = requirement(!force && nodeVer, eng, 'node')
  const npm = requirement(npmVer, eng, 'npm')
  if (!step('engines', atom(nodeVer), atom(npmVer), node, npm, !!force)) {
    throw Object.assign(new Error(rules.engine), {
      pkgid: target._id,
      current: { node: nodeVer, npm: npmVer },
      required: eng,
      code: rules.engineCode,
    })
  }
}

// Read the host's ldd file as text only. No command is run. Keep the
// report fallback local and restore process settings even on a throw.
const detect = () => {
  let source
  try {
    source = readFileSync('/usr/bin/ldd', 'utf8')
  } catch {
    const previous = process.report.excludeNetwork
    try {
      process.report.excludeNetwork = true
      const report = process.report.getReport()
      return step('report', !!report.header?.glibcVersionRuntime,
        Array.isArray(report.sharedObjects) ? report.sharedObjects : [])
    } finally {
      process.report.excludeNetwork = previous
    }
  }
  return step('family', source)
}

let family
const libcFor = os => {
  if (os === 'linux') {
    if (family === undefined) {
      family = detect()
    }
    return family
  }
}

const checkList = (value, list) => {
  const input = []
  let entry
  if (typeof list === 'string') {
    list = [list]
  }
  for (const item of list) {
    if (typeof item !== 'string') {
      entry = item
      input.push(null)
      break
    }
    input.push(item)
  }
  const result = step('check', typeof value === 'string' ? value : null, input)
  if (result === null) {
    // A prior negation can have stopped the upstream loop before this
    // invalid entry. Only the selected error branch reads the bad value.
    entry.charAt(0)
  }
  return result
}

const checkPlatform = (target, force = false, environment = {}) => {
  if (force) {
    return
  }
  const os = environment.os || process.platform
  const cpu = environment.cpu || process.arch
  const libc = environment.libc || libcFor(os)
  const osOk = !target.os || checkList(os, target.os)
  const cpuOk = !target.cpu || checkList(cpu, target.cpu)
  const libcOk = !target.libc || checkList(libc, target.libc)
  const unknown = target.libc && !libc
  if (!osOk || !cpuOk || !libcOk || unknown) {
    throw Object.assign(new Error(rules.platform), {
      pkgid: target._id, current: { os, cpu, libc },
      required: { os: target.os, cpu: target.cpu, libc: target.libc },
      code: rules.platformCode,
    })
  }
}

module.exports = { checkEngine, checkPlatform }
