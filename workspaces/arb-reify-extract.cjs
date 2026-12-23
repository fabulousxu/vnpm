'use strict'

const { constants: fs, lstatSync } = require('node:fs')
const { chmod, open, readdir, rm, stat, unlink } = require('node:fs/promises')
const { join, relative, resolve } = require('node:path')
const { call } = require('./arb-client.cjs')
const { problem } = require('./bridge.cjs')
const { route } = require('./arb-ideal-fetch.cjs')
const { cacheDir } = require('./pack-download.cjs')
const { withTmp, extract } = require('./arb-ideal-extract.cjs')
const contents = require('./arb-reify-contents.cjs')
const { directoryAt, parent } = require('./arb-reify-path.cjs')

const step = (...args) => call('arb.reifyExtract', args)
const regular = info => {
  if (!info.isFile() || info.nlink !== 1) {
    throw problem('EPACKUNSAFE', 'Expected a regular staged file')
  }
}

// The cache may use a different filesystem. Hold both parent descriptors
// across the copy, create files exclusively, and apply the mode computed
// by the decoder only to the newly opened destination.
const copy = async (from, to) => {
  const source = await open(from, fs.O_RDONLY | fs.O_NONBLOCK | fs.O_NOFOLLOW)
  try {
    const info = await source.stat()
    regular(info)
    const target = await open(to, fs.O_WRONLY | fs.O_EXCL | fs.O_CREAT | fs.O_NOFOLLOW, 0o600)
    try {
      await target.writeFile(await source.readFile())
      await target.chmod(info.mode & 0o777)
    } finally {
      await target.close()
    }
  } finally {
    await source.close()
  }
}

// Plan the entire copy before removing the first old entry. Any retained
// node_modules subtree must be a directory, and no new file can replace
// an entry within it. A concurrent creator is checked again by O_EXCL.
const prepare = async (from, to, removed) => {
  const jobs = [{ from, to, root: true }]
  for (const job of jobs) {
    const rows = await directoryAt(job.from, false, async source => {
      const entries = await readdir(source, { withFileTypes: true })
      step('children', entries.map(row => row.name))
      for (const row of entries) {
        if (!row.isDirectory()) {
          regular(lstatSync(join(source, row.name)))
        }
      }
      return entries
    })
    job.files = []
    for (const row of rows) {
      const path = join(job.to, row.name)
      if (!job.fresh && !removed.has(path)) {
        const old = await existing(path)
        if (old && !(row.isDirectory() && old.isDirectory())) {
          throw Object.assign(problem('EEXIST', 'Occupied package entry'), { path })
        }
      }
      if (row.isDirectory()) {
        jobs.push({ from: join(job.from, row.name), to: path, fresh: job.fresh || removed.has(path) })
      } else {
        job.files.push(row.name)
      }
    }
  }
  return jobs
}

const existing = async path => {
  try {
    return await parent(path, false, key => lstatSync(key, { throwIfNoEntry: false }))
  } catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
}

// Preserve the slot mode and any pre-created sparse directories.
const merge = async jobs => {
  for (const { from, to, root, files } of jobs) {
    await directoryAt(from, false, source =>
      directoryAt(to, true, async (target, made) => {
        if (!root && made) {
          await chmod(target, (await stat(source)).mode & 0o777)
        }
        for (const name of files) {
          await copy(join(source, name), join(target, name))
        }
      }))
  }
}

module.exports = async (arb, spec, path, opts) => {
  const dest = resolve(path)
  const slot = relative(arb.path, dest)
  const cache = cacheDir(opts)
  if (cache === arb.path) {
    step('project', slot, dest, arb.path, cache)
  } else {
    step('target', slot, dest, cache)
  }
  // Reject a disallowed source before creating the cache or the slot.
  // Reparse inside the private session before actually fetching bytes.
  route({ raw: spec }, opts)
  return withTmp(cache, {}, async dir => {
    const result = await extract(spec, dir, opts)
    const entries = await contents(dest)
    const recursive = step('clean', slot, entries.map(entry => relative(arb.path, entry)))
    for (const [i, entry] of entries.entries()) {
      if (!recursive[i] && (await existing(entry))?.isDirectory()) {
        throw Object.assign(problem('EISDIR', 'Expected a single package entry'), { path: entry })
      }
    }
    const jobs = await prepare(dir, dest, new Set(entries))
    for (const [i, entry] of entries.entries()) {
      await parent(entry, false, key =>
        recursive[i] ? rm(key, { recursive: true, force: true }) : unlink(key))
    }
    await merge(jobs)
    return result
  })
}
