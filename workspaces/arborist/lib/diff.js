'use strict'

const { call } = require('../../arb-client.cjs')
const choose = require('../../arb-decision.cjs')
const { scope, accepts } = require('../../arb-diff-scope.cjs')
const { initialize, decide } = require('../../arb-diff-action.cjs')
const rules = call('arb.diffTree', null)

const allChildren = node => {
  while (choose(rules.rootLink, { node: () => node, root: () => node.isRoot, link: () => node.isLink })) {
    node = node.target
  }
  const found = new Map()
  if (node) {
    for (const owner of [node, ...node.fsChildren]) {
      for (const child of owner.children.values()) {
        found.set(child.path, child)
      }
    }
  }
  return found
}

function * pairs (actual, ideal) {
  const left = allChildren(actual)
  const right = allChildren(ideal)
  if (!left.size && !right.size) {
    return
  }
  const paths = []
  const ids = new Map()
  const id = key => {
    if (!ids.has(key)) {
      ids.set(key, paths.length)
      paths.push(key)
    }
    return ids.get(key)
  }
  const order = call('arb.diffTree', [[...left.keys()].map(id), [...right.keys()].map(id)])
  for (const i of order) {
    yield [left.get(paths[i]), right.get(paths[i])]
  }
}

const transfer = (actual, ideal) => {
  const bundled = ideal.package.bundleDependencies
  if (choose(rules.graft, {
    actual: () => actual, bundled: () => bundled, nonempty: () => bundled.length,
  })) {
    // Setting a parent mutates both child maps. Finish the scan first.
    const moved = []
    for (const node of actual.children.values()) {
      if (node.inBundle) {
        moved.push(node)
      }
    }
    for (const node of moved) {
      node.parent = ideal
    }
  }
}

// An unchanged node does not get a Diff object. Expand its children at
// the same level before returning to the next pair of siblings.
const gather = diff => {
  const { filterSet, omit } = diff
  const children = []
  const stack = [pairs(diff.actual, diff.ideal)]
  while (stack.length) {
    const next = stack.at(-1).next()
    if (next.done) {
      stack.pop()
      continue
    }
    let [actual, ideal] = next.value
    if (!accepts(filterSet, actual, ideal)) {
      continue
    }
    if (ideal?.shouldOmit?.(omit)) {
      ideal.inert = true
    }
    if (ideal?.inert) {
      ideal = undefined
    }
    if (!choose(rules.present, { actual: () => actual, ideal: () => ideal })) {
      continue
    }
    const action = decide(actual, ideal)
    const route = choose(rules.route, { changed: () => action, removed: () => action === rules.remove })
    if (route === 'flatten') {
      diff.unchanged.push(ideal)
      transfer(actual, ideal)
      stack.push(pairs(actual, ideal))
    } else {
      if (route === 'remove') {
        diff.removed.push(actual)
      }
      children.push(new Diff({ actual, ideal, filterSet, omit }))
    }
  }
  if (!children.length) {
    diff.leaves.push(diff)
  }
  return children
}

class Diff {
  constructor (options) {
    initialize(this, options)
  }

  static calculate ({ actual, ideal, filterNodes = [], omit = new Set() }) {
    const filterSet = scope(actual, ideal, filterNodes)
    const root = new Diff({ actual, ideal, filterSet, omit })
    const stack = [{ diff: root }]
    while (stack.length) {
      const frame = stack.at(-1)
      const { diff } = frame
      if (!frame.children) {
        frame.children = gather(diff)
        for (let i = frame.children.length - 1; i >= 0; i--) {
          stack.push({ diff: frame.children[i] })
        }
      } else {
        for (const child of frame.children) {
          child.parent = diff
          for (const field of rules.merge) {
            diff[field].push(...child[field])
          }
        }
        diff.children = frame.children
        stack.pop()
      }
    }
    return root
  }
}

module.exports = Diff
