'use strict'

const { homedir } = require('node:os')
const { resolve } = require('node:path')
const { call, problem } = require('./bridge.cjs')
const { send } = require('./binary.cjs')
const source = require('./pack-source.cjs')
const store = require('./pack-store.cjs')
const { seal } = require('./pack-claims.cjs')
const { steps } = require('./pack-directory.cjs')

const cacheDir = opts => opts.cache ? resolve(opts.cache) : resolve(homedir(), '.npm/_cacache')
const begin = opts => call('pack.begin', cacheDir(opts))

const follow = (path, opts, registry) => call('pack.follow', [path, source.policies(opts), registry])

// Pacote reports the time to *start* reading by digest, including on a
// cache miss. A successful read is already checked against the strongest
// claim in Lean. Do not replace the caller's alternatives with that one hash.
const cached = async (entry, opts, integrity) => {
  const spec = entry.name ? entry.name + '@' + entry.from : entry.from
  const start = Date.now()
  const pending = store.get(cacheDir(opts), integrity)
  try {
    process.emit('log', 'http', 'cache', `${spec} ${Date.now() - start}ms (cache hit)`)
  } catch (error) {
    // Drain the child without dropping a secondary process failure.
    await pending.then(() => { throw error }, other => { throw new AggregateError([error, other]) })
  }
  let packet
  try {
    packet = await pending
  } catch (error) {
    const [retry, corrupt] = await call('pack.miss', String(error.code))
    if (corrupt) {
      process.emit('log', 'warn', 'tarball',
        `cached data for ${spec} (${integrity}) seems to be corrupted. Refreshing cache.`)
    }
    if (!retry) {
      throw error
    }
    process.emit('log', 'silly', 'tarball', `no local data for ${spec}. Extracting by manifest.`)
    return null
  }
  if (typeof opts.size === 'number' && opts.size && opts.size !== packet.body.length) {
    return source.verified(packet.body, entry.fetch, entry.from, integrity, opts)
  }
  return Object.assign(packet.body, { integrity, resolved: entry.fetch, from: entry.from })
}

const load = async (entry, opts, claim, transfer) => {
  const [lookup, integrity] = await call('pack.lookup', [!!opts.preferOnline, claim == null ? null : String(claim)])
  if (lookup) {
    const hit = await cached(entry, opts, integrity)
    if (hit) {
      return hit
    }
  }
  const spec = entry.name ? entry.name + '@' + entry.from : entry.from
  return source.retry(spec, integrity, () => transfer(entry, opts, integrity))
}

// Inspect the first copy in memory. Never extract library tar entries
// onto disk or act on scripts declared by those entries.
const manifest = async (entry, opts, obtain) => {
  await begin(opts)
  const first = await obtain(entry, opts)
  const { metadata: [pkg, pin] } = await send('pack.inspect', null, first)
  return { pkg, pin, claim: first.integrity, resolved: first.resolved }
}

const finish = async (entry, opts, info, obtain) => {
  const next = await follow(info.resolved, opts, entry.registry)
  const [early, main, late] = await steps(entry, false)
  if (early.length || main.length !== 1 || main[0] !== 'archive') {
    throw problem('EAPIPROTOCOL', 'Unexpected download actions')
  }
  const payload = await obtain(next, { ...opts, integrity: info.claim })
  // The first copy may have no public integrity field. Use a local
  // measurement to bind it to the second copy without changing the API.
  const { body, metadata } = entry.registry
    ? await seal(info.input, payload)
    : await send('pack.release', info.pin, payload)
  const { integrity, resolved, from } = payload
  const data = Object.assign(body, { integrity, resolved, from })
  for (const event of late) {
    if (event !== 'write') {
      throw problem('EAPIPROTOCOL', 'Unexpected download action')
    }
    await store.write(data, info.pkg, opts.packDestination, opts.dryRun, metadata)
  }
  return data
}

module.exports = { begin, cacheDir, load, manifest, finish, follow }
