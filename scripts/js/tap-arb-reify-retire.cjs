'use strict'

const t = require('tap')
const { resolve } = require('node:path')
const Arborist = require('../vnpm-adapter/workspaces/arborist')
const retirePath = require('../vnpm-adapter/workspaces/arborist/lib/retire-path.js')
const start = Symbol.for('retireShallowNodes')
const undo = Symbol.for('rollbackRetireShallowNodes')
const rename = Symbol.for('renamePath')
const trash = Symbol.for('trashList')

const project = t => {
  const path = t.testdir()
  const arb = new Arborist({ path, offline: true })
  const dir = name => resolve(path, 'node_modules', name)
  const bin = dir('.bin/x')
  const child = (action, key) => ({ action, actual: { path: dir(key), binPaths: [bin] } })
  arb.diff = { children: [child('ADD', 'new'), child('CHANGE', 'x'), child('REMOVE', 'old')] }
  const paths = [dir('x'), bin, dir('old')]
  return { arb, paths, retired: paths.map(retirePath) }
}

t.test('restore each package and shared bin once, reset the table on reuse', async t => {
  const { arb, paths, retired } = project(t)
  const moves = []
  arb[rename] = async (...pair) => { moves.push(pair) }
  await arb[start]()
  t.same([...arb[trash]], retired)
  const error = new Error('original')
  t.equal(await arb[undo](error).catch(e => e), error)
  t.same(moves, paths.map((from, i) => [from, retired[i]]).concat(retired.map((to, i) => [to, paths[i]])))
  arb.diff.children.length = 0
  await arb[start]()
  t.equal(await arb[undo](error).catch(e => e), error)
  t.equal(moves.length, 6)
})

t.test('strict rollback retains earlier cleanup and later restoration failures', async t => {
  const { arb, paths } = project(t)
  arb[rename] = async () => {}
  await arb[start]()
  const er = new Error('stop')
  const errors = paths.map((_, i) => new Error('failed ' + i))
  arb[rename] = async (_, to) => { throw errors[paths.indexOf(to)] }
  t.equal(await arb[undo](er).catch(e => e), er)
  er.code = 'ESTRICTALLOWSCRIPTS'
  const earlier = new Error('failed cleanup', { cause: new Error('busy') })
  const list = [earlier]
  const result = await arb[undo](er, list).catch(e => e)
  t.type(result, AggregateError)
  t.equal(result.code, 'EREIFYROLLBACK')
  t.equal(result.cause, er)
  t.equal(result.errors[0], earlier)
  t.same(list, result.errors)
  t.same(result.errors.slice(1).map(f => f.cause), errors)
  t.equal(result.message, ['Failed to restore the previous installation:', '  failed cleanup: busy',
    ...paths.map((path, i) => `  Failed to restore ${path}: failed ${i}`),
    'Fix these errors, then run the install again to repair node_modules.'].join('\n'))
})

t.test('complete pending moves even if a later request already rejected', async t => {
  const { arb } = project(t)
  const queue = []
  arb[rename] = () => new Promise((resolve, reject) => queue.push({ resolve, reject }))
  let finished = false
  const result = arb[start]().finally(() => { finished = true }).catch(e => e)
  t.equal(queue.length, 3)
  queue[2].reject(new Error('later'))
  queue[1].resolve()
  await new Promise(resolve => setImmediate(resolve))
  t.notOk(finished)
  const error = new Error('first')
  queue[0].reject(error)
  t.equal(await result, error)
})
