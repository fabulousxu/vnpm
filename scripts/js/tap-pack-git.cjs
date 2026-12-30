'use strict'

const t = require('tap')
const fs = require('node:fs')
const { execFileSync } = require('node:child_process')
const { join } = require('node:path')
const { pathToFileURL } = require('node:url')
const { Readable } = require('node:stream')
const inject = require('./fixtures/vnpm-inject.cjs')
const pack = require('../vnpm-adapter/workspaces/libnpmpack')
const git = require('../vnpm-adapter/workspaces/git.cjs')
const api = require('../vnpm-adapter/workspaces/pack-git.cjs')
const life = require('../vnpm-adapter/workspaces/pack-git-prepare.cjs')
const { send } = require('../vnpm-adapter/workspaces/binary.cjs')
const protocol = { code: 'EAPIPROTOCOL' }

const create = (t, scripts = {}) => {
  const pkg = { name: 'p', version: '1.0.0', scripts }
  const root = t.testdir({
    repo: { 'package.json': JSON.stringify(pkg), '.gitignore': 'secret' }, ignore: 'local-only',
  })
  const repo = join(root, 'repo')
  const command = (...args) => execFileSync('/usr/bin/git', args, { cwd: repo }).toString().trim()
  command('init', '-q', '-b', 'main')
  command('add', '.')
  command('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'setup')
  const id = command('rev-parse', 'HEAD')
  const url = 'git+' + pathToFileURL(repo)
  const opts = { cache: join(root, 'cache'), offline: true, globalIgnoreFile: join(root, 'ignore') }
  return { root, repo, id, opts, url }
}

t.test('real checkout, revision errors and offline route', async t => {
  const { repo, root, url, opts } = create(t)
  const cwd = repo
  t.equal(await git.is({ cwd }), true)
  t.equal(await git.is({ cwd: root }), false)
  t.type(await git.is({}), 'boolean')
  t.equal(await git.isClean({ cwd }), true)
  await t.rejects(git.spawn(['add', 'missing'], { cwd }), { code: 128, message: 'An unknown git error occurred' })
  await t.rejects(git.spawn(['ls-files', '--error-unmatch', 'missing'], { cwd }), { code: 1, stderr: /pathspec/ })
  const disabled = inject('git.cjs', { 'child.cjs': { which: { sync: () => null } } })
  await t.rejects(disabled.spawn(['status'], {}), { code: 'ENOGIT' })
  const raw = await pack(url, opts)
  const copy = await pack(url, { ...opts, dryRun: false, packDestination: root, integrity: raw.integrity })
  t.same(raw, copy)
  t.same(fs.readFileSync(join(root, 'p-1.0.0.tgz')), raw)
  await t.rejects(pack(url + '#missing', opts), { code: 1, stderr: /pathspec/ })
  await t.rejects(pack(url + '#semver:5', opts), { code: /^(ETARGET|ENOVERSIONS)$/ })
  await t.rejects(pack('git+file:///no-such-vnpm-test-repo', opts), { code: 'EGIT' })
  await t.rejects(api.hosted({}, {}), { code: 'EGIT' })
  for (const gitShallow of [true, false, undefined]) {
    await t.rejects(pack('git+https://git.test/u/test.git', { ...opts, cafile: '/dummy', gitShallow }),
      { code: 'ENOTCACHED' })
  }
  const warnings = await api.plan(url + '#other:ignored', opts, true)
  t.equal(warnings.warnings.length, 1)
  const missing = inject('pack-git.cjs', {
    'pack-directory.cjs': { steps: async () => [[], [], ['unexpected']] },
  })
  await t.rejects(missing.build(url, {}, opts), protocol)
  const invalid = inject('pack-git.cjs', { 'binary.cjs': {
    send: async () => ({ metadata: {}, body: Buffer.of(1) }),
  } })
  await t.rejects(invalid.archive(warnings, opts, null), protocol)
})

t.test('Git retry options, ordered notices and typed failures', async t => {
  const spec = 'git+https://git.test/u/test.git'
  const cases = [
    [{ fetchRetries: 0, fetchRetryFactor: '2', fetchRetryMintimeout: 5 },
      { fetchRetries: 0, fetchRetryMintimeout: 5 }],
    [{ retry: [0, 3, NaN, '4'] }, { retry: [0, 3, null, null] }],
    [{ retry: { retries: 2, maxTimeout: 1, factor: 4, irrelevant: true } },
      { retry: { retries: 2, maxTimeout: 1, factor: 4, forever: false } }],
    [{ retry: { retries: Infinity } }, { retry: { forever: true } }],
    [{ retry: { forever: true, minTimeout: 0 } }, { retry: { forever: true, minTimeout: 0 } }],
  ]
  for (const [opts, plan] of cases) {
    const job = await api.plan(spec, opts, true)
    t.equal(job.network, true)
    t.strictSame(job.input[3].gitRetry, plan)
  }
  const opts = { cache: t.testdir(), offline: true }
  const job = await api.plan(spec, opts, true)
  const events = []
  const observe = (level, category, message) => {
    if (category === 'git') events.push([level, message])
  }
  process.on('log', observe)
  t.teardown(() => process.off('log', observe))
  const read = request => api.objects(job, opts, true, undefined, undefined, request)
  const bytes = Buffer.from('archive')
  const packet = await read(async (method, [args]) => {
    t.equal(method, 'pack.gitNetwork')
    t.equal(args[0], job.input)
    return { metadata: { gitEvents: ['retry one', 'retry two'], value: ['main'] }, body: bytes }
  })
  t.strictSame(packet.metadata, ['main'])
  t.equal(packet.body, bytes)
  t.strictSame(events.splice(0), [['silly', 'retry one'], ['silly', 'retry two']])
  for (const connection of [true, false]) {
    const detail = { code: 128, signal: null, stdout: '', stderr: 'fixture failure' }
    const source = Object.assign(new Error('failed'), {
      gitEvents: ['last attempt'], gitFailure: [connection, detail, 3],
    })
    const failure = await read(async () => { throw source }).catch(e => e)
    t.type(failure, connection ? git.GitConnectionError : git.GitUnknownError)
    t.equal(failure.message, 'failed')
    t.strictSame({ ...failure }, detail)
    t.equal(failure.shouldRetry(2), connection)
    t.equal(failure.shouldRetry(3), false)
    t.equal(Object.hasOwn(source, 'gitEvents'), false)
    t.strictSame(events.splice(0), [['silly', 'last attempt']])
  }
  const other = Object.assign(new Error('interrupted'), { gitEvents: ['interrupted'] })
  t.equal(await read(async () => { throw other }).catch(e => e), other)
  t.equal(Object.hasOwn(other, 'gitEvents'), false)
  t.strictSame(events, [['silly', 'interrupted']])
})

t.test('Git authorization, repeat visits and native install', async t => {
  const { root, url, repo, opts, id } = create(t, { prepare: 'echo prepared >> prepared' })
  const allowScripts = { [url]: true, skipped: 1 }
  const a = await pack(url, { ...opts, allowScripts: [] })
  const inherited = await pack(url, { ...opts, allowScripts })
  const saved = process.env.npm_config_ignore_scripts
  t.equal(saved, 'true')
  let b
  try {
    // The outer npm test --ignore-scripts also reaches the nested
    // installer. Exercise the normal install in this authored repo too.
    process.env.npm_config_ignore_scripts = 'false'
    b = await pack(url, { ...opts, allowScripts })
  } finally {
    process.env.npm_config_ignore_scripts = saved
  }
  const events = bytes => execFileSync('/usr/bin/tar', ['-xOzf', '-', 'package/prepared'],
    { input: bytes, encoding: 'utf8' })
  t.equal(events(inherited), 'prepared\n')
  t.equal(events(b), 'prepared\nprepared\n')
  t.not(a.integrity, b.integrity)
  const again = await pack(url, { ...opts, allowScripts, ignoreScripts: true })
  t.same(again, a)
  await t.rejects(pack(url, { ...opts, dangerouslyAllowAllScripts: true, npmBin: 'npm' }), { code: 'ENOTSUP' })
  const old = process.env._PACOTE_NO_PREPARE_
  process.env._PACOTE_NO_PREPARE_ = url + '#' + id
  try {
    const c = await pack(url, { ...opts, allowScripts, foregroundScripts: true, scriptShell: '/bin/sh' })
    t.equal(events(c), 'prepared\n')
    t.same(c, inherited)
    t.not(c.integrity, a.integrity)
    t.not(c.integrity, b.integrity)
  } finally {
    if (old === undefined) {
      delete process.env._PACOTE_NO_PREPARE_
    } else {
      process.env._PACOTE_NO_PREPARE_ = old
    }
  }
  t.notOk(fs.existsSync(join(repo, 'prepared')))
  const link = join(root, 'link')
  fs.symlinkSync(opts.cache, link)
  const denied = { code: 'EPACKUNSAFE' }
  await t.rejects(life.workspace(link, () => t.fail('followed a symlink')), denied)
  await t.rejects(life.workspace(opts.cache, async ({ dir }) => {
    fs.renameSync(dir, join(root, 'moved'))
    fs.mkdirSync(dir)
  }), denied)
  const stage = { dir: repo, check: async () => {} }
  for (const action of [{}, { history: null, args: [] }, { history: 'rev', args: null }]) {
    await t.rejects(life.finish(stage, action, {}), protocol)
  }
})

t.test('successful install without a prepare hook', async t => {
  const { opts, url } = create(t, { prepack: 'exit 75' })
  const data = await pack(url, { ...opts, dangerouslyAllowAllScripts: true })
  t.type(data.integrity, 'string')
})

t.test('hosted response failures do not retry invalid or damaged archives', async t => {
  const root = t.testdir()
  const sha = 'a'.repeat(40)
  const spec = 'github:test/test#' + sha
  const opts = { cache: join(root, 'cache'), retry: { retries: 0 } }
  const data = fs.readFileSync(join(__dirname, 'fixtures/git-test.tgz'))
  const failures = [
    [Object.assign(new Error('other'), { statusCode: 300 }), null],
    [Object.assign(new Error('unknown'), { statusCode: 600 }), null],
    [new Error('transport'), null],
    [Object.assign(new Error('missing'), { statusCode: 404 }), '404'],
    [Buffer.from('not a tarball'), 'format'],
    [Buffer.of(31, 139, 8), 'broken'],
    [data, 'success'],
  ]
  for (const [outcome, mode] of failures) {
    const calls = []
    const sendPrepared = async config => {
      t.equal(config.fixed, true)
      if (outcome instanceof Error) {
        throw outcome
      }
      if (mode !== 'success') {
        config.onReply('http', 'fetch', 'hosted response')
      }
      return { body: Readable.from([outcome]) }
    }
    // The transport and object store boundaries are synthetic. The
    // archive parser, fallback decision, re-pack and receipt are real.
    const binary = async (method, args, body, path) => {
      calls.push(method)
      if (method === 'pack.gitFallback') {
        t.equal(args[1], mode === 'format' ? null : '404')
        if (mode === 'format') {
          t.same(body, outcome)
        }
        const input = args[0][0].slice(0, 3)
        const reply = await send('pack.gitArchive', input, data, path)
        return { ...reply, metadata: [reply.metadata, 'main'] }
      }
      return send(method, args, body, path)
    }
    const library = inject('pack-git.cjs', {
      'registry.cjs': { sendPrepared }, 'binary.cjs': { send: binary },
    })
    const job = await library.plan(spec, opts, true)
    const first = library.manifest(job, opts)
    if (mode === null) {
      await t.rejects(first, outcome)
      t.same(calls, [])
    } else if (mode === 'broken') {
      await t.rejects(first, { code: 'TAR_BAD_ARCHIVE' })
      t.same(calls, ['pack.gitArchive'])
    } else {
      const info = await first
      t.type(info.pin, 'string')
      t.equal(calls.includes('pack.gitFallback'), mode !== 'success')
      const next = await library.manifest(job, { ...opts, integrity: info.claim })
      t.equal(next.pin, info.pin)
    }
  }
})

t.test('keep different discovery choices for the requested and pinned object', async t => {
  const sha = 'a'.repeat(40)
  const url = 'git+https://example.invalid/p.git#'
  const opts = { cache: join(t.testdir(), 'cache'), gitShallow: true, retry: { retries: 0 } }
  const library = inject('pack-git.cjs', {
    'binary.cjs': { send: async (method, args) => {
      t.equal(method, 'pack.gitNetwork')
      t.equal(args[1], true)
      return { metadata: { resolved: url + sha, hint: 'release', sourceHint: null } }
    } },
  })
  const short = await library.plan(url + sha.slice(0, 9), opts, true)
  const read = await library.manifest(short, opts)
  t.equal(read.resolved, url + sha)
  t.equal(read.hint, 'release')
  t.equal(read.transport.sourceHint, null)
  t.equal(read.transport.shallow, true)
  t.equal(read.transport.retry.retry.retries, 0)
})
