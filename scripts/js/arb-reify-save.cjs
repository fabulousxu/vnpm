'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const { resolve } = require('node:path')
const { old, run } = require('./arb-live.cjs')
const { files, write, graph } = require('./arb-tree.cjs')
const { call } = require('../../workspaces/arb-client.cjs')
const original = old('@npmcli/arborist')
const current = require('../../workspaces/arborist')
const save = Symbol.for('saveIdealTree')
const names = Symbol.for('updateNames')
const all = Symbol.for('updateAll')
const added = Symbol.for('resolvedAdd')
const indent = Symbol.for('indent')

const record = path => files(path).map(([file, mode, count, , , bytes]) => [file, mode, count, bytes])

const trial = (id, options) => async (Api, trace) => {
  const path = resolve('save-' + id)
  const file = resolve(path, 'package.json')
  const { mask = 0, spec = '1', mode, version = '1.2.3', savePrefix = '^' } = options
  const initial = { name: 'app', description: 'extra', dependencies: { z: '2', old: '1' },
    peerDependencies: { old: '1' }, patchedDependencies: { old: 'patches/old.patch' }, scripts: { test: 'old' } }
  if (options.oldGroups) {
    Object.assign(initial, options.oldGroups)
  }
  const data = JSON.stringify(initial, null, mask & 1 ? '\t' : 2) + '\n'
  const raw = mask & 2 ? data.replace(/\n/g, '\r\n') : data
  write(path, { ...(!options.create && { 'package.json': options.raw ?? raw }), ws: {} })
  const abs = spec.replace('<here>', path)
  const pkg = { name: 'app', version: '1.0.0', dependencies: { z: '2', a: abs } }
  if (options.dev) {
    pkg.devDependencies = { a: abs }
  }
  if (options.peer) {
    pkg.peerDependencies = { a: options.peer }
  }
  if (options.optional) {
    pkg.optionalDependencies = { a: options.optional }
  }
  if (options.bundle) {
    pkg.bundleDependencies = ['a']
  }
  if (options.extra) {
    pkg[options.group] = { ...pkg[options.group], ...options.extra }
  }
  if (options.newGroups) {
    Object.assign(pkg, options.newGroups)
  }
  const tree = new Api.Node({ path, pkg })
  const meta = new Api.Shrinkwrap({ path })
  meta.reset()
  if (!options.unset) {
    meta.filename = resolve(path, 'package-lock.json')
  }
  tree.meta = meta
  const arb = new Api({ path, offline: true, idealTree: tree, savePrefix,
    packageLock: !options.noLock, formatPackageLock: !(mask & 4), global: options.global, dryRun: options.dry })
  const member = new Api.Node({ root: tree, path: resolve(path, 'ws'), pkg: {
    name: 'member', version: '2.0.0', dependencies: { a: '*', z: '2' },
  } })
  const z = new Api.Node({ parent: tree, name: 'z', pkg: { name: 'z', version: '2.3.4' } })
  new Api.Node({ parent: z, name: 'nested', pkg: { name: 'nested', version: '1.2.3' } })
  if (!options.absent) {
    new Api.Node({ parent: tree, name: 'a', pkg: { name: options.pname || 'a', version } })
  }
  if (mask & 8) {
    tree.package[indent] = mask & 1 ? '\t' : ''
  }
  const previous = tree.edgesOut.get('a')
  if (mode === 'all') {
    arb[all] = true
  } else if (mode === 'named') {
    arb[names] = ['a', 'nonexistent']
  } else if (mode !== 'remove') {
    arb[added] = [{ name: 'a', tree }]
    if (options.member) {
      arb[added].push({ name: 'a', tree: member })
    }
  }
  if (mode === 'remove' || options.member) {
    Object.defineProperty(arb, 'explicitRequests', { value: [{ from: member }, { from: tree }, { from: member }] })
  }
  if (options.track) {
    const selected = []
    const requests = [{
      get name () {
        trace.push(['read', 'request'])
        if (options.track === 'fail') {
          throw new Error('addition interrupted')
        }
        if (options.track === 'grow') {
          selected.push('z')
        } else if (options.track === 'clear') {
          selected.length = 0
        }
        return 'a'
      },
      tree,
    }]
    if (['clear', 'named', 'both'].includes(options.track)) {
      selected.push('z')
    }
    const additions = ['none', 'named'].includes(options.track) ? [] : requests
    for (const [key, label, value] of [
      [all, 'all', options.track === 'all'], [names, 'names', selected],
      [added, 'added', additions], ['explicitRequests', 'explicit', [{ from: tree }, { from: tree }]],
    ]) {
      Object.defineProperty(arb, key, { get () {
        trace.push(['read', label])
        return value
      } })
    }
  }
  if (!options.real) {
    meta.save = async opts => {
      trace.push(['lock', opts, record(path)])
      if (options.failure) {
        throw new Error('metadata not saved')
      }
    }
  }
  const time = (phase, name) => {
    if (name === 'reify:save') {
      trace.push([phase, name])
    }
  }
  const before = fs.existsSync(file) && fs.statSync(file).ino
  process.on('time', time)
  try {
    return await arb[save]({ save: options.save, saveType: options.saveType })
  } finally {
    process.off('time', time)
    trace.push([tree.edgesOut.get('a') === previous, graph(tree, Api), record(path),
      before && fs.statSync(file).ino === before])
    fs.rmSync(path, { recursive: true })
  }
}

// A save can observe three distinct values of options.saveType. The
// mutable package and all of its fields must also be read in npm order.
const liveSave = (id, types, dev, secondary, local) => async (Api, trace) => {
  const path = resolve('live-save-' + id)
  write(path, { 'package.json': '{"name":"app"}' })
  const watch = (key, spec) => new Proxy({ a: spec }, {
    set (obj, field, value) {
      trace.push(['set', key, field, value])
      obj[field] = value
      return true
    },
    deleteProperty (obj, field) {
      trace.push(['remove', key, field])
      return delete obj[field]
    },
  })
  const source = {
    dependencies: watch('prod', '1'),
    devDependencies: dev ? watch('dev', '1') : {},
    peerDependencies: watch('peer', secondary),
    optionalDependencies: watch('optional', '2'),
    bundleDependencies: ['a'],
  }
  const pkg = new Proxy(source, {
    get (obj, key) {
      trace.push(['field', String(key)])
      return obj[key]
    },
  })
  const edge = { type: 'prod', spec: local ? 'file:../a' : '1', to: { packageName: 'a', version: '1.2.3' } }
  const tree = {
    path, realpath: path, isRoot: true, isTop: true, edgesOut: new Map([['a', edge]]),
    get package () { trace.push(['read']); return pkg },
    set package (value) { trace.push(['refresh', value === pkg]) },
    meta: { save: async opts => { trace.push(['lock', opts]) } },
  }
  const arb = new Api({ path, idealTree: tree, offline: true, savePrefix: '^' })
  arb[added] = [{ tree, name: 'a' }]
  trace.length = 0
  let pos = 0
  try {
    return await arb[save]({
      get saveType () {
        const value = types[pos++]
        trace.push(['type', value])
        if (value === 'fail') {
          throw Object.assign(new Error('save type changed'), { code: 'ETYPE' })
        }
        return value
      },
    })
  } finally {
    trace.push(['result', source, record(path)])
    fs.rmSync(path, { recursive: true })
  }
}

const tests = async (compare, protect) => {
  let index = 0
  const test = async (options, problem = false) => {
    const { state } = await compare(trial(index++, options))
    assert.equal(!!state.error, problem, JSON.stringify(options) + ': ' + state.error?.message)
  }
  for (const types of [['prod', 'dev', 'prod'], ['dev', 'peer', 'dev'], ['peer', 'optional', 'prod'],
    ['prod', 'prod', 'dev'], ['prod', 'prod', 'prod'], ['dev', 'dev', 'dev'],
    ['fail'], ['prod', 'fail'], ['dev', 'prod', 'fail'], [undefined]]) {
    for (const dev of [true, false]) {
      for (const local of [true, false]) {
        for (const secondary of ['1', '2']) {
          const { state, effects } = await compare(liveSave(index++, types, dev, secondary, local))
          assert.equal(!!state.error, types.includes('fail'))
          assert.deepEqual(effects.filter(row => row[0] === 'type').map(row => row[1]), types)
          assert.equal(effects.some(row => row[0] === 'lock'), !state.error)
        }
      }
    }
  }
  for (const spec of ['*', '1.2.x', '>=1 <1.3', '>=1 <4', '=1.2.3', '1.2.3', 'latest',
    'npm:b@1', 'npm:b@1.2.x', 'file:../folder', 'file:<here>/dep.tgz', 'github:org/lib#v1',
    'git+https://github.com/org/lib.git#v2', 'git+ssh://git@example.test/org/lib.git#v3',
    'https://example.test/lib.tgz']) {
    for (const savePrefix of ['', '^', '~']) {
      for (const mode of ['add', 'named', 'all']) {
        await test({ spec, mode, savePrefix, pname: spec.startsWith('npm:') ? 'b' : 'a',
          mask: index % 16, member: mode === 'add', bundle: !!(index & 1) })
      }
    }
  }
  for (const mode of ['add', 'named', 'all', 'remove']) {
    for (let mask = 0; mask < 64; ++mask) {
      await test({ mode, mask, save: !!(mask & 1), dry: !!(mask & 2), global: !!(mask & 4),
        create: !!(mask & 8), absent: !!(mask & 16), noLock: !!(mask & 32) })
    }
  }
  for (const dev of [true, false]) {
    for (const peer of ['1', '2', undefined]) {
      for (const optional of ['1', '2', undefined]) {
        for (const spec of ['1', 'file:../dir']) {
          await test({ dev, peer, optional, spec, mask: index % 16, saveType: dev ? 'dev' : undefined })
          await test({ dev, peer, optional, spec, mask: index % 16 })
        }
      }
    }
  }
  for (const saveType of ['prod', 'optional', 'peer', 'peerOptional']) {
    await test({ saveType, peer: '*', optional: '*', dev: true })
  }
  for (const raw of ['null', 'bad json', '{ "name": "broken"']) {
    await test({ raw }, true)
  }
  await test({ failure: true }, true)
  await test({ real: true, unset: true }, true)
  for (let mask = 0; mask < 16; mask++) {
    await test({ mask, real: true, mode: mask & 2 ? 'remove' : 'add', member: !!(mask & 1) })
  }
  // Equal English weights must preserve input order in each group.
  for (const ids of [['z', 'é', 'e\u0301', 'éa', 'Ω', 'x'],
    ['@s/a', '@s/ü', '@s/Ü', '@s/u\u0308', '@s/z', '@s/x'],
    ['z', '中', '😀', 'ß', 'ss', 'm'], ['U', 'u', 'm_', 'm-', 'É', 'E']]) {
    for (const order of [ids, [...ids].reverse()]) {
      for (const group of ['dependencies', 'devDependencies', 'peerDependencies', 'optionalDependencies']) {
        const extra = Object.fromEntries(order.map((id, i) => [id, '2.' + i + '.0']))
        await test({ extra, group, mode: 'remove', mask: index % 4 })
        await test({ extra, group, mode: 'add', mask: index % 4 })
      }
    }
  }
  // update-dependencies preserves names from original production and
  // peer declarations only if the peer is still present in the result.
  for (const ids of [['m', 'r', 't', 'k'], ['é', 'e\u0301', 'x', '𐐀'],
    ['10', '2', '01', 'test'], ['@s/q', '@s/a', '@s/b', '@s/o']]) {
    for (const names of [ids, [...ids].reverse()]) {
      const fields = (keys, major) => Object.fromEntries(keys.map((k, i) => [k, major + '.' + i + '.0']))
      const oldGroups = {
        dependencies: fields(names, '1'),
        peerDependencies: fields(names.slice(0, 3), '2'),
      }
      for (const peers of [names, names.slice(1), []]) {
        for (const optional of [names, names.slice(0, 1)]) {
          const newGroups = {
            dependencies: { ...fields(names.slice(1), '3'), z: '2', a: '1' },
            optionalDependencies: fields(optional, '4'),
            peerDependencies: fields([...peers].reverse(), '5'),
          }
          for (const mode of ['add', 'remove']) {
            await test({ oldGroups, newGroups, mode, mask: index % 4 })
          }
        }
      }
    }
  }
  // Assert both implementations observe live getters in order. In
  // particular, do not decide whether names are empty before additions.
  for (const [track, save, sequence] of [
    ['all', true, 'all all'],
    ['all', false, 'all'],
    ['none', true, 'all names all added names explicit'],
    ['named', true, 'all names all added names names explicit'],
    ['named', false, 'all names'],
    ['add', true, 'all names all added added request names explicit'],
    ['both', true, 'all names all added added request names names explicit'],
    ['grow', true, 'all names all added added request names names explicit'],
    ['clear', true, 'all names all added added request names explicit'],
    ['fail', true, 'all names all added added request'],
  ]) {
    const { state, effects } = await compare(trial(index++, { track, save }))
    assert.deepEqual(effects.filter(row => row[0] === 'read').map(row => row[1]), sequence.split(' '), track)
    if (track === 'fail') {
      assert.equal(state.error?.message, 'addition interrupted')
      assert(!effects.some(row => row[0] === 'lock'))
    } else {
      assert(!state.error)
    }
  }
  for (const kind of ['symlink', 'hardlink', 'directory']) {
    const { state } = await protect(async Api => {
      const path = resolve('unsupported-' + kind)
      const file = resolve(path, 'package.json')
      const target = resolve(path, 'original')
      write(path, { original: '{"name":"keep"}' })
      if (kind === 'symlink') {
        fs.symlinkSync('original', file)
      } else if (kind === 'hardlink') {
        fs.linkSync(target, file)
      } else {
        fs.mkdirSync(file)
      }
      const before = files(path)
      const tree = new Api.Node({ path, pkg: { name: 'app' } })
      const arb = new Api({ path, idealTree: tree, offline: true, packageLock: false })
      Object.defineProperty(arb, 'explicitRequests', { value: [{ from: tree }] })
      await assert.rejects(arb[save]({}), { code: 'EUNSAFEFILE' })
      assert.deepEqual(files(path), before)
      fs.rmSync(path, { recursive: true })
    })
    assert(!state.error)
  }
  const international = { dependencies: { é: '1', z: '2' } }
  const row = [0, 0, 0]
  for (const bad of [true, 'plan', [], {}, ['preferred', 1, ''], ['manifest', {}, []], ['exact', false, '*'],
    ['manifest', {}, international], ['manifest', {}, international, null],
    ['manifest', {}, international, [row]], ['manifest', {}, international, [row, row, row]],
    ['manifest', {}, international, [row, [0, 0, 2]]], ['manifest', {}, international, [row, [0, 1, 1]]]]) {
    const { state } = await protect(() => call('arb.reifySave', bad))
    assert.equal(state.error.properties[1][0][3][1], 'EAPIPROTOCOL')
  }
}

run('arb-reify-save', 'arborist/reify', current, tests, original)
  .catch(error => { console.error(error); process.exitCode = 1 })
