'use strict'

const { resolve, delimiter } = require('node:path')
const { call } = require('./arb-client.cjs')
const choose = require('./arb-decision.cjs')
const tasks = require('./arb-ideal-tasks.cjs')
const runScript = require('./run-script.cjs')
const rules = call('arb.rebuildScript', null)
const removed = Symbol.for('trashList')
const handle = Symbol.for('handleOptionalFailure')

const execute = async (arb, state, node, event, stdio, timer) => {
  const {
    path, name, integrity, resolved, optional, peer, dev, devOptional, package: pkg, location, isInStore,
  } = node.target
  if (choose(rules.skip, {
    removed: () => arb[removed].has(path), link: () => node.isLink, stored: () => node.target?.isInStore,
  })) {
    return
  }

  const label = timer + ':' + location
  process.emit('time', 'start', label)
  process.emit('log', 'info', 'run', pkg._id, event, location, pkg.scripts[event])
  const env = {
    npm_package_resolved: resolved,
    npm_package_integrity: integrity,
    npm_package_json: resolve(path, 'package.json'),
    ...call('arb.rebuildScript', [!!optional, !!dev, !!peer, !!devOptional]),
  }
  if (isInStore) {
    const parent = resolve(path, ...name.split('/').map(() => '..'))
    env.NODE_PATH = [parent, process.env.NODE_PATH].filter(Boolean).join(delimiter)
  }

  const pending = runScript({ event, path, pkg, stdio, env, scriptShell: arb.options.scriptShell })
    .catch(error => {
      const { code, signal } = error
      process.emit('log', 'info', 'run', pkg._id, event, { code, signal })
      throw error
    }).then(({ args, code, signal, stdout, stderr }) => {
      arb.scriptsRun.add({
        pkg, path, event, cmd: args && args[args.length - 1], env, code, signal, stdout, stderr,
      })
      process.emit('log', 'info', 'run', pkg._id, event, { code, signal })
    })
  await (state.handleOptionalFailure ? arb[handle](node, pending) : pending)
  process.emit('time', 'end', label)
}

module.exports = async (arb, state, event) => {
  const queue = state.queues[event]
  if (!queue.length) {
    return
  }
  const timer = rules.timer + event
  process.emit('time', 'start', timer)
  const foreground = { foreground: () => arb.options.foregroundScripts }
  const stdio = choose(rules.stdio, foreground)
  const workers = choose(rules.workers, foreground) ?? undefined
  await tasks(queue.map(node => () => execute(arb, state, node, event, stdio, timer)), workers)
  process.emit('time', 'end', timer)
}
