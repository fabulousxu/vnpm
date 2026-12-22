'use strict'

const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const { setImmediate: tick } = require('node:timers/promises')
const { mkdirSync, writeFileSync, symlinkSync } = require('node:fs')
const { resolve, join } = require('node:path')
const { pathToFileURL } = require('node:url')
const { suite, payload, sri, brief } = require('./archive-http.cjs')
const { root, cache, out, reset, capture, make, normalize } = require('./archive-files.cjs')
const { packageTimes, settled } = require('./archive-cache.cjs')
const { send } = require('../../workspaces/binary.cjs')
const local = require('../../workspaces/libnpmdiff')
const npm = process.argv[2]
const upstream = require(join(npm, 'workspaces/libnpmdiff'))
const pack = require(join(npm, 'workspaces/libnpmpack'))
const cwd = process.cwd()
const name = '@s/demo'
const left = './left'
const right = 'file:./right'
const nested = './node_modules/@s/demo/node_modules/inner'

const files = (dir, version, hooks, installed, extra = {}) => {
  const path = join(root, dir)
  mkdirSync(join(path, 'lib'), { recursive: true })
  const wait = hooks === 'http' ? 'n=0; while [ ! -f ../released ]; do ' +
    'n=$((n+1)); [ "$n" -lt 500 ] || exit 88; /usr/bin/sleep .02; done; ' : ''
  const scripts = hooks ? { prepare: wait + 'echo "$npm_lifecycle_event" >> ../marker-' + dir,
    prepack: 'exit 78', postpack: 'exit 79' } : installed ? { prepare: 'exit 80' } : undefined
  const pkg = { name, version, scripts, bin: { run: 'run' }, ...extra }
  writeFileSync(join(path, 'package.json'), JSON.stringify(pkg) + '\n')
  const first = version === '1.0.0'
  writeFileSync(join(path, 'run'), 'echo ok', { mode: first ? 0o755 : 0o644 })
  writeFileSync(join(path, 'same'), 'unchanged')
  writeFileSync(join(path, 'lib/data.png'), Buffer.from([0, 254, first ? 1 : 2]))
  writeFileSync(join(path, 'lib/index.js'), first ? 'a\nb\nc d\n' : 'a\nc   d\nlast')
  writeFileSync(join(path, 'lib/文本'), first ? '你好\n' : '你好🎁\n')
  writeFileSync(join(path, first ? 'drop' : 'add'), '')
}
const setup = hooks => {
  reset()
  files('left', '1.0.0', hooks)
  files('right', '2.0.0', hooks)
  files('noversion', undefined)
  files('node_modules/@s/demo', '1.0.0', false, true)
  files(nested, '1.1.3', false, true)
  files('packages/x/node_modules/y', '3.0.4', false, true)
  symlinkSync('../packages/x', join(root, 'node_modules/x'))
  writeFileSync(join(root, 'package.json'), '{"name":"root","version":"1.0.0"}')
}

const check = async (origin, foreign, run) => {
  const one = await make(pack, '1.0.0')
  const two = await make(pack, '2.0.0')
  const url = origin + '/r/one.tgz'
  const base = { registry: origin + '/r/', retry: { retries: 0 }, packDestination: out }
  const good = payload(one)
  const doc = [200, {}, JSON.stringify({ name, 'dist-tags': { latest: '1.0.0' },
    versions: { '1.0.0': { name, version: '1.0.0',
      dist: { tarball: url, integrity: sri('sha512', one) } } } })]
  const repo = resolve('repo')
  const source = 'git+' + pathToFileURL(repo)
  mkdirSync(repo)
  process.env.GIT_CONFIG_NOSYSTEM = '1'
  process.env.GIT_ALLOW_PROTOCOL = 'file'
  const git = (...args) => execFileSync('/usr/bin/git', args, { cwd: repo })
  git('init', '-q', '-b', 'main')
  writeFileSync(join(repo, 'package.json'), JSON.stringify({ name, version: '0.9.0' }))
  git('add', 'package.json')
  git('-c', 'user.name=test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'fixture')
  const id = git('rev-parse', 'HEAD').toString().trim()
  const execute = async (original, specs, options, recipe, hooks, isGit) => {
    setup(hooks)
    writeFileSync(join(root, 'one.tgz'), one)
    writeFileSync(join(root, 'two.tgz'), two)
    const opts = Object.freeze({ ...base, ...options })
    const start = Date.now()
    // The remote and directory actions are concurrent. For this schedule
    // release the second GET only after observing the directory constructor.
    let release
    const started = new Promise(done => { release = done })
    let transfers = 0
    const watch = (level, section) => {
      if (hooks === 'http' && level === 'http' && ++transfers === 2) {
        writeFileSync(join(root, 'released'), 'HTTP first\n', { flag: 'wx' })
      }
      if (level === 'silly' && section === 'packumentCache') {
        release()
      }
    }
    const plan = recipe.length === 2 && hooks !== 'http' ? [recipe[0], [...recipe[1], () => started]] : recipe
    process.on('log', watch)
    const row = await run(original, plan, async () => {
      process.chdir(root)
      try {
        const text = await (original ? upstream : local)(specs, opts)
        assert.equal(typeof text, 'string')
        if (isGit) {
          const tmp = join(opts.cache || resolve(cwd, 'home/.npm/_cacache'), 'tmp')
          await settled(tmp, resolve(cwd, 'git-residual.jsonl'), original)
        }
        return Buffer.from(text)
      } finally {
        process.chdir(cwd)
      }
    }, capture).finally(() => process.off('log', watch))
    // One lookup can fail synchronously while its peer is still reading
    // package.json. Keep the original observation, then verify the full
    // tree again before the next independent fixture can replace it.
    if (row.error) {
      const pending = Date.now()
      do {
        await tick()
        assert(Date.now() - pending < 10000)
      } while (process.getActiveResourcesInfo().some(r => r.startsWith('FSReq') || r === 'ProcessWrap'))
      assert.deepStrictEqual(capture(), row.side)
    }
    if (recipe.length === 2) {
      const dir = row.events.findIndex(e => e[1] === 'packumentCache')
      const done = row.events.findLastIndex(e => e[0] === 'http')
      if (hooks === 'http') {
        assert.equal(transfers, 2)
        assert(done > 0 && dir > done, brief(row.events))
      } else {
        assert(dir > 0 && done > dir, brief(row.events))
      }
    }
    const end = Date.now()
    for (const [key, record] of Object.entries(row.side)) {
      if (key.includes('/index-v5/') && record[1] !== null) {
        const hashLine = Buffer.from(record[1], 'base64').toString('utf8').split('\n')[1]
        const { key: first } = JSON.parse(hashLine.split('\t')[1])
        const verify = first.startsWith('pacote:tarball:') ? packageTimes : normalize
        verify({ [key]: record }, start, end)
      }
    }
    return row
  }
  let direct = 0
  let failed = 0
  let prepared = 0
  let contrasts = 0
  let protection = 0
  const pair = async (specs, opts = {}, recipe = [], failure = false, hooks = false, isGit = false) => {
    const a = await execute(true, specs, opts, recipe, hooks, isGit)
    const b = await execute(false, specs, opts, recipe, hooks, isGit)
    try {
      assert.deepStrictEqual(b, a)
    } catch (err) {
      console.error(brief({ direct, specs, opts }))
      throw err
    }
    assert.equal(a.rest, 0)
    assert.equal(!!a.error, failure, brief({ direct, specs, opts, a }))
    for (const dir of ['left', 'right']) {
      const marker = a.side['project/marker-' + dir]
      if (hooks && !failure && !opts.ignoreScripts && specs.includes(dir === 'left' ? left : right)) {
        assert.equal(Buffer.from(marker[1], 'base64').toString(), 'prepare\n')
        prepared++
      } else {
        assert(!marker)
      }
    }
    assert(!Object.keys(a.side).some(s => s.startsWith('project/out/') || s.endsWith('proof-of-execution')))
    direct++
    failed += failure
    return a
  }

  for (const args of [undefined, null, {}, false, 2, [], ['x'], ['a', 'b', 'c'], 'ab', { length: 2 },
    { length: '2' }, new Array(2), [null, left], [right, 3], [{}, left], [left, '@'],
    ['./missing', right], [left, './absent.tgz'], ['ftp://host.tld/x', left]]) {
    await pair(args, {}, [], true, true)
  }
  for (const opts of [{}, { diffNameOnly: true }, { color: true }, { diffNoPrefix: true },
    { diffIgnoreAllSpace: true, diffUnified: 0 }, { diffUnified: 1, diffText: true },
    { diffFiles: ['lib', 'run'] }, { diffFiles: ['*.js', './add', 'lib\\文本'] },
    { diffFiles: ['never'] }, { diffFiles: ['lib/data.png'], color: true },
    { diffSrcPrefix: 'old/', diffDstPrefix: 'new/', tagVersionPrefix: 'release/' }]) {
    for (const args of [[left, right], [right, left], [left, left], ['./noversion', right],
      ['./one.tgz', 'file:./two.tgz'], ['./node_modules/@s/demo', left],
      [nested, left], ['./node_modules/x/node_modules/y', right], [right, './one.tgz'],
      [{ raw: 'file:./left' }, { name: 'a', rawSpec: './right' }]]) {
      await pair(args, opts)
    }
  }
  for (const opts of [{}, { ignoreScripts: true }, { dryRun: false }, { diffNameOnly: true }]) {
    for (const args of [[left, right], [right, nested], [left, './one.tgz']]) {
      await pair(args, opts, [], false, true)
    }
  }
  for (const opts of [{ where: join(root, 'left') }, { where: join(root, 'other') }]) {
    await pair(['../left', '../right'], opts)
  }
  for (const arg of [source, source + '#' + id, source + '#main']) {
    await pair([arg, right], {}, [], false, false, true)
    await pair([left, arg], { cache }, [], false, false, true)
  }
  for (const [arg, plan] of [[url, [good, good]], [name, [doc, good]], [name + '@1', [doc, good]],
    ['alias@npm:' + name, [doc, good]]]) {
    for (const opts of [{}, { cache }, { diffNameOnly: true }, { diffFiles: ['package.json'] }]) {
      await pair([arg, right], opts, plan)
      await pair([left, arg], opts, plan)
    }
    await pair([left, arg], {}, plan, false, 'http')
    await pair([arg, right], { cache }, plan, false, 'http')
    await pair([left, arg], {}, [[404, {}, '{}']], true, true)
    await pair([arg, right], { allowRemote: 'none' }, arg === url ? [] : plan, arg === url)
    await pair([arg, left], {}, [plan[0], [403, {}, '{"error":"blocked"}']], true)
  }
  for (const [arg, first] of [[url, good], [name, doc], [name + '@1', doc]]) {
    const plan = [first, payload(two)]
    const a = await execute(true, [arg, left], {}, plan, false)
    const b = await execute(false, [arg, left], {}, plan, false)
    assert(Buffer.from(a.ok.bytes, 'base64').toString().includes('2.0.0'))
    assert.equal(b.error.own.code, 'EINTEGRITY')
    assert.equal(a.rest + b.rest, 0)
    assert.deepStrictEqual(a.wire, b.wire)
    assert.deepStrictEqual(a.side, b.side)
    contrasts++
  }
  const flags = ['3', false, false, false, false, '', '', '']
  const a = ['one', String(one.length)]
  const b = ['two', String(two.length)]
  const body = Buffer.concat([one, two])
  for (const [input, bytes, code] of [
    [null, body], [[flags, [], a], body], [[flags, [], a, b], one],
    [[flags, [], a, b], Buffer.concat([body, Buffer.from([0])])],
    [[flags, [], ['a', '-1'], b], body], [[flags, [], a, ['b', 'bad']], body],
    [[flags, [false], a, b], body], [[[], [], a, b], body],
    [[flags, [], a, ['b', '0']], one, 'EDIFFUNTAR'], [[flags, [], ['a', '0'], b], two, 'EDIFFUNTAR'],
  ]) {
    const result = await run(false, [], async () => (await send('diff.compare', input, bytes)).body)
    assert.equal(result.error.own.code, code || 'EAPIPROTOCOL')
    protection++
  }
  console.log(JSON.stringify({ direct, failed, prepared, contrasts, protection }))
}
suite('pair.jsonl', check).catch(err => { console.error(err); process.exitCode = 1 })
