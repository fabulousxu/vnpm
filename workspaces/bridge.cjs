'use strict'

// Development-only transport to the adjacent Lean build. There is no
// package-manager lookup and no executable selected by caller input.
const { spawnSync, execFile } = require('node:child_process')
const { resolve } = require('node:path')
const { TextDecoder } = require('node:util')
const { AsyncLocalStorage } = require('node:async_hooks')

const binary = resolve(__dirname, '../.lake/build/bin/vnpm-api')
const version = 'vnpm/1'
const maxBuffer = 64 * 1024 * 1024
const problem = (code, message) => Object.assign(new Error(message), { code })

const options = () => {
  const env = { NODE_DISABLE_COMPILE_CACHE: '1', VNPM_API_NODE: process.execPath }
  for (const key of ['PATH', 'HOME', 'TMPDIR', 'LANG', 'LC_ALL', 'TZ']) {
    if (process.env[key] !== undefined) {
      env[key] = process.env[key]
    }
  }
  return { env, maxBuffer, windowsHide: true }
}

const request = (method, args) => {
  const raw = Buffer.from(JSON.stringify([version, method, args]))
  if (raw.length > maxBuffer) {
    throw problem('EAPISIZE', 'vnpm API frame too large')
  }
  return raw
}

const response = bytes => {
  let frame
  try {
    frame = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes))
  } catch {
    throw problem('EAPIPROTOCOL', 'Invalid vnpm API response')
  }
  return unpack(frame)
}

const unpack = frame => {
  if (!Array.isArray(frame) || frame.length !== 3 || frame[0] !== version ||
      typeof frame[1] !== 'boolean') {
    throw problem('EAPIPROTOCOL', 'Invalid vnpm API response')
  }
  const [, ok, payload] = frame
  if (ok) {
    return payload
  }
  if (!payload || typeof payload.name !== 'string' || typeof payload.message !== 'string' ||
      typeof payload.code !== 'string' || !payload.details || typeof payload.details !== 'object' ||
      Array.isArray(payload.details)) {
    throw problem('EAPIPROTOCOL', 'Invalid vnpm API error')
  }
  const Constructor = payload.name === 'TypeError' ? TypeError : payload.name === 'RangeError' ? RangeError : Error
  const error = new Constructor(payload.message)
  if (error.name !== payload.name) {
    error.name = payload.name
  }
  if (payload.code) {
    error.code = payload.code
  }
  for (const [key, value] of Object.entries(payload.details)) {
    if (!['name', 'message', 'stack', 'code', '__proto__', 'constructor', 'prototype'].includes(key)) {
      Object.defineProperty(error, key, { value, enumerable: true, writable: true, configurable: true })
    }
  }
  throw error
}

const callSync = (method, args) => {
  const child = spawnSync(binary, [], { ...options(), input: request(method, args) })
  if (child.error) {
    throw child.error
  }
  if (child.status !== 0 || child.stderr.length) {
    throw problem('EAPIPROCESS', 'vnpm API process failed')
  }
  return response(child.stdout)
}

// The async calls have the same size and exit checks as the sync path.
// Wait for close so a broken pipe cannot mask an executable lookup error.
const single = (method, args) => new Promise((resolve, reject) => {
  const raw = request(method, args)
  let writeError
  const child = execFile(binary, [], { ...options(), encoding: 'buffer' }, (err, stdout, stderr) => {
    if (err) {
      return reject(typeof err.code === 'string' ? err : problem('EAPIPROCESS', 'vnpm API process failed'))
    }
    if (writeError || stderr.length) {
      return reject(writeError || problem('EAPIPROCESS', 'vnpm API process failed'))
    }
    try {
      resolve(response(stdout))
    } catch (error) {
      reject(error)
    }
  })
  child.stdin.on('error', error => { writeError = error })
  child.stdin.end(raw)
})

const scoped = new AsyncLocalStorage()
const call = (method, args) => (scoped.getStore() || single)(method, args)

module.exports = { callSync, call, scoped, unpack, binary, maxBuffer, options, problem, request, response }
