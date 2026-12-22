'use strict'

const { gzipSync } = require('node:zlib')
const { callSync } = require('./bridge.cjs')
const { fetch, getAgent, CachePolicy, FetchError, NotCachedError } = require('./provider.cjs')
const { prepare } = require('./registry-options.cjs')

class HttpErrorBase extends Error {}
class HttpErrorGeneral extends HttpErrorBase {}
class HttpErrorAuthOTP extends HttpErrorBase {}
class HttpErrorAuthIPAddress extends HttpErrorBase {}
class HttpErrorAuthUnknown extends HttpErrorBase {}

const failures = { HttpErrorGeneral, HttpErrorAuthOTP, HttpErrorAuthIPAddress, HttpErrorAuthUnknown }

const failure = async (method, res, opts) => {
  const bytes = await res.buffer().catch(() => null)
  let body = bytes
  try {
    body = JSON.parse(bytes.toString('utf8'))
  } catch {
    // Keep the exact bytes for non-JSON responses.
  }
  const structured = body && typeof body === 'object' && !Buffer.isBuffer(body)
  const detail = structured ? String(body.error || body.message || JSON.stringify(body)) : ''
  const [name, code, message, id, prompt] = callSync('registry.failure', {
    status: String(res.status),
    reason: res.statusText,
    method,
    url: res.url,
    challenge: res.headers.get('www-authenticate'),
    hint: Boolean(bytes?.includes('one-time pass')),
    detail,
  })
  const error = new failures[name]()
  Object.assign(error, {
    name, headers: res.headers.raw(), statusCode: res.status, code, method, uri: res.url, body,
    pkgid: opts.spec ? String(opts.spec) : id ?? undefined,
    message,
  })
  if (prompt && typeof opts.otpPrompt === 'function') {
    const otp = await Promise.resolve().then(() => opts.otpPrompt()).catch(() => null)
    if (otp) {
      return otp
    }
  }
  throw error
}

const report = (res, method, start, emit = (...args) => process.emit('log', ...args)) => {
  const [label, line] = callSync('registry.report', {
    method, url: res.url, status: String(res.status),
    attempts: res.headers.get('x-fetch-attempts'),
    cache: res.headers.get('x-local-cache-status'),
    elapsed: String(Math.max(0, Date.now() - start)),
  })
  emit('http', label, line)
}

// A redirected request must stay in the registry path and retain exactly
// the same credential selection, including the port and the TLS identity.
const redirect = (res, input, method, hops) => {
  try {
    const next = callSync('registry.redirect', {
      input, url: res.url, method, status: String(res.status),
      hops: String(hops), location: res.headers.get('location'),
    })
    if (next && new URL(next[0]).href !== next[0]) {
      throw Object.assign(new TypeError('Ambiguous registry URL'), { code: 'ERR_INVALID_URL' })
    }
    return next
  } catch (error) {
    if (error.name === 'FetchError') {
      throw new FetchError(error.message, error.type, { code: error.code })
    }
    throw error
  }
}

const requestRaw = async (plan, opts, body) => {
  let { url, method } = plan
  if (!plan.permit) {
    throw new NotCachedError(url)
  }
  const offline = plan.mode === 'only-if-cached'
  const headers = { ...plan.headers }
  // make-fetch-happen may bypass the cache for a non-storable request.
  // Keep the actual connection boundary closed in cache-only mode.
  const agent = offline ? { addRequest: () => { throw new NotCachedError(url) } } : opts.agent
  const settings = {
    headers, agent, redirect: 'manual', cache: plan.mode, cachePath: opts.cache,
    ca: opts.ca, cert: plan.tls.cert || opts.cert, key: plan.tls.key || opts.key,
    strictSSL: opts.strictSSL === undefined ? true : opts.strictSSL,
    integrity: opts.integrity, algorithms: opts.algorithms, memoize: opts.memoize,
    maxSockets: opts.maxSockets === undefined ? 12 : opts.maxSockets,
    timeout: opts.timeout === undefined ? 300000 : opts.timeout || 30000,
    signal: opts.signal, localAddress: opts.localAddress, proxy: opts.httpsProxy || opts.proxy,
    noProxy: opts.noProxy === undefined ? process.env.NOPROXY : opts.noProxy,
    retry: opts.retry || { retries: opts.fetchRetries, factor: opts.fetchRetryFactor,
      minTimeout: opts.fetchRetryMintimeout, maxTimeout: opts.fetchRetryMaxtimeout },
  }
  for (let hops = 0; ; hops++) {
    const init = { ...settings, method, body }
    if (offline && !CachePolicy.storable(new fetch.Request(url, init), init)) {
      throw new NotCachedError(url)
    }
    const res = await fetch(url, init)
    if (res.status >= 300 && res.status < 400) {
      let next
      try {
        next = redirect(res, plan.input, method, hops)
      } catch (error) {
        res.body.resume()
        throw error
      }
      if (next) {
        res.body.resume()
        if (plan.fixed) {
          const message = plan.fixed === 'registry' ? 'Unexpected registry redirect' : 'Unexpected Git archive redirect'
          throw Object.assign(new Error(message), { code: 'EUNSAFEREDIRECT' })
        }
        // The provider forwards the preceding Request's normalized
        // Headers, including the connection policy added by the agent.
        const replay = new fetch.Headers(settings.headers)
        if (!replay.has('connection')) {
          const selected = getAgent(url, { ...init, signal: undefined })
          replay.set('connection', selected ? 'keep-alive' : 'close')
        }
        if (res.status === 303 || method !== next[1]) {
          body = null
          replay.delete('content-length')
        }
        settings.headers = Object.fromEntries(replay)
        ;[url, method] = next
        continue
      }
    }
    if (res.headers.has('npm-notice') && !res.headers.has('x-local-cache')) {
      process.emit('log', 'notice', '', res.headers.get('npm-notice'))
    }
    return res
  }
}

const exchange = async (plan, opts, body, start) => {
  const res = await requestRaw(plan, opts, body)
  if (res.status >= 400) {
    report(res, plan.method, start)
    return { otp: await failure(plan.method, res, opts) }
  }
  res.body.once('end', () => report(res, plan.method, start, plan.onReply))
  if (opts.ignoreBody) {
    res.body.resume()
  }
  return { res }
}

function send (path, options) {
  return sendPrepared(prepare(path, options), options)
}

function sendPrepared (plan, options) {
  const { headers } = plan
  let { body } = options
  if (body) {
    const json = typeof body !== 'string' && !Buffer.isBuffer(body)
    if (json) {
      body = JSON.stringify(body)
    }
    headers['content-type'] ||= json ? 'application/json' : 'application/octet-stream'
    if (options.gzip) {
      body = gzipSync(body)
      headers['content-encoding'] = 'gzip'
    }
  }
  const run = async () => {
    for (;;) {
      const { res, otp } = await exchange(plan, options, body, Date.now())
      if (res) {
        return res
      }
      headers['npm-otp'] = otp
    }
  }
  return Promise.resolve().then(run)
}

module.exports = { send, sendPrepared, requestRaw, report }
