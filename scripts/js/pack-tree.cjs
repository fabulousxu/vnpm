'use strict'

// libnpmpack/lib/index.js -> pacote/lib/dir.js -> npm-packlist.
// The caller's tree controls selection. Only the on-disk bytes may be packed.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join, resolve, dirname } = require('node:path')
const { createHash } = require('node:crypto')
const npm = process.argv[2]
const upstream = require(join(npm, 'workspaces/libnpmpack'))
const Arborist = require(join(npm, 'workspaces/arborist'))
const tar = require(join(npm, 'node_modules/tar'))
const pack = require('../../workspaces/libnpmpack')
const CandidateArborist = require('../../workspaces/arborist')
const { send } = require('../../workspaces/binary.cjs')
const app = resolve('project')
const base = { name: 'demo', version: '1.0.0' }
const slot = name => join(app, 'node_modules', name)
const trace = 'pack-tree.jsonl'
let direct = 0
let protection = 0
let archives = 0

const create = (path, data) => {
  fs.mkdirSync(dirname(path), { recursive: true })
  fs.writeFileSync(path, typeof data === 'string' ? data : JSON.stringify(data))
}

const setup = () => {
  create(join(app, 'package.json'), {
    ...base, files: ['disk.js'], dependencies: { a: '*', '@s/foo': '*', link: '*' },
    devDependencies: { dev: '*' },
  })
  for (const name of ['disk.js', 'selected.js', 'README.md', 'main.js', 'bin', 'src/data', 'patches/a.patch']) {
    create(join(app, name), name)
  }
  create(join(app, '.npmignore'), 'disk.js\n')
  create(join(app, '.npmrc'), 'audit=false\n')
  for (const [name, deps] of [['a', { b: '*', '@s/foo': '*' }], ['b', { a: '*' }], ['@s/foo', {}], ['dev', {}]]) {
    create(join(slot(name), 'package.json'), { ...base, name, dependencies: deps })
    create(join(slot(name), 'index.js'), name)
    create(join(slot(name), 'extra'), name)
  }
  const link = join(app, 'packages/link')
  create(join(link, 'package.json'), { ...base, name: 'link' })
  create(join(link, '.npmignore'), 'drop\n')
  create(join(link, 'drop'), 'not included')
  create(join(link, 'index.js'), 'linked')
  fs.symlinkSync('../packages/link', slot('link'))
}

const run = async (original, get) => {
  const messages = []
  const log = (...row) => messages.push(row)
  process.on('log', log)
  let result
  try {
    const data = await get()
    const files = []
    const done = new Promise((ok, fail) => {
      tar.list({ onentry: e => files.push(e.path) }).once('end', ok).once('error', fail).end(data)
    })
    await done
    assert.equal(data.integrity, 'sha512-' + createHash('sha512').update(data).digest('base64'))
    result = { bytes: data.toString('base64'), files, from: data.from, resolved: data.resolved, integrity: data.integrity }
  } catch (e) {
    result = { name: e.name, code: e.code, message: e.message }
  } finally {
    process.off('log', log)
  }
  result.messages = messages
  fs.appendFileSync(trace, JSON.stringify({ original, result }) + '\n')
  return result
}

const compare = async (label, make, extra = {}) => {
  const invoke = async (program, original) => {
    const reads = []
    const tree = make(reads)
    const row = await run(original, () => program(app, { ignoreScripts: true, tree, ...extra }))
    return { ...row, reads }
  }
  const a = await invoke(upstream, true)
  const b = await invoke(pack, false)
  const { bytes: actual, ...left } = b
  const { bytes: expected, ...right } = a
  assert.deepEqual(left, right, label)
  assert.ok(actual && expected, label)
  assert.equal(actual, expected, label)
  assert.ok(a.files.includes('package/package.json'))
  assert.ok(!a.files.some(name => name.endsWith('/.npmrc')))
  archives++
  direct++
  return a
}

const main = async () => {
  setup()
  const real = await new Arborist({ path: app }).loadActual()
  const candidate = await new CandidateArborist({ path: app }).loadActual()
  const raw = fs.readFileSync(join(app, 'package.json'))
  // Prevent an accidental second loadActual during tarball construction.
  create(join(app, '.npm-extension.cjs'), 'throw new Error("tree was reloaded")')
  for (const files of [undefined, [], ['src'], ['selected.js', 'patches']]) {
    for (const bundleDependencies of [[], ['a'], ['missing', 'dev'], ['@s/foo'], ['link'], ['link', 'a', 'dev']]) {
      real.package.files = files
      real.package.bundleDependencies = bundleDependencies
      const row = await compare(JSON.stringify({ files, bundleDependencies }), () => real)
      assert.equal(row.files.includes('package/node_modules/b/index.js'), bundleDependencies.includes('a'))
      assert.equal(row.files.includes('package/node_modules/link/index.js'), bundleDependencies.includes('link'))
      assert.ok(!row.files.includes('package/node_modules/link/drop'))
      assert.ok(!row.files.includes('package/node_modules/dev/index.js'))
    }
  }

  // Only these five fields may drive package selection. The manifest,
  // lifecycle options and bytes of the package are owned by the filesystem.
  for (const props of [{}, { files: [] }, { files: ['selected.js'] }, { files: ['src'] },
    { files: ['src'], main: 'main.js', browser: 'selected.js', bin: { command: 'bin' } },
    { files: ['patches'], patchedDependencies: { a: 'patches/a.patch' } }]) {
    for (const isProjectRoot of [true, false]) {
      await compare(JSON.stringify({ props, isProjectRoot }), () => ({
        package: { ...props, get unrelated () { throw new Error('unrelated metadata accessed') } },
        isProjectRoot, get inventory () { throw new Error('unused inventory') },
      }))
    }
  }

  for (const project of [true, false]) {
    for (const state of ['absent', 'peer', 'dev', 'missing', 'normal', 'optional']) {
      const make = reads => {
        const target = { isProjectRoot: false, package: { files: ['extra'] } }
        const dependency = { path: slot('a'), target }
        const edge = {
          get peer () { reads.push('peer'); return state === 'peer' },
          get dev () { reads.push('dev'); return state === 'dev' },
          get to () { reads.push('to'); return state === 'missing' ? null : dependency },
        }
        const pkg = project ? { bundleDependencies: ['a'] }
          : state === 'optional' ? { optionalDependencies: { a: '*' } } : { dependencies: { a: '*' } }
        return {
          package: { ...pkg, files: [] }, isProjectRoot: project,
          edgesOut: { get (name) { reads.push('get ' + name); return state === 'absent' ? null : edge } },
        }
      }
      const row = await compare(project + '/' + state, make)
      const included = ['normal', 'optional'].includes(state)
      assert.equal(row.files.includes('package/node_modules/a/extra'), included)
      assert.ok(!row.files.includes('package/node_modules/a/index.js'))
    }
  }

  const member = join(app, 'ws/pkg')
  create(join(member, 'package.json'), { ...base, name: 'pkg', files: ['index.js'] })
  create(join(member, '.npmignore'), 'hide')
  create(join(member, 'index.js'), 'nested package')
  create(join(member, 'hide'), 'ignored when read as a normal directory')
  for (const source of [real, candidate]) {
    for (const workspaces of [null, new Map(), new Map([['pkg', member]])]) {
      for (const bundleDependencies of [[], ['a', 'link']]) {
        const tree = {
          package: { files: ['ws'], bundleDependencies }, isProjectRoot: true,
          workspaces, edgesOut: source.edgesOut,
        }
        await compare('workspace map and Arborist edges', () => tree)
      }
    }
  }
  assert.deepEqual(fs.readFileSync(join(app, 'package.json')), raw)
  const reject = async (fn, code) => {
    const result = await run(false, fn)
    assert.equal(result.code, code)
    assert.ok(!result.bytes)
    protection++
  }
  const node = [{}, false, true]
  for (const invalid of [null, [], [node], [node, [null]], [null, []]]) {
    await reject(() => send('pack.tar', [app, base, app, [], '', invalid]), 'EAPIPROTOCOL')
  }
  const outside = resolve('outside')
  create(join(outside, 'package.json'), base)
  for (const [path, dest, linked, code] of [
    [outside, outside, false, 'EINVALIDPACKLIST'],
    [slot('b'), slot('b'), false, 'EINVALIDPACKLIST'],
    [slot('a'), outside, true, 'EINVALIDPACKLIST'],
    [slot('a'), slot('b'), false, 'EINVALIDPACKLIST'],
    [slot('a'), slot('b'), true, 'EINVALIDPACKLIST'],
  ]) {
    const entry = ['a', path, dest, linked, node]
    await reject(() => send('pack.tar', [app, base, app, [], '', [node, [entry]]]), code)
  }
  console.log(JSON.stringify({ direct, archives, protection }))
}

main().catch(e => { console.error(e); process.exitCode = 1 })
