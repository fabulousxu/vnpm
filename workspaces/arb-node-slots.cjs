'use strict'

// Private symbols are shared only across the pieces of Node. Link and
// other consumers use the corresponding global symbols where required.
module.exports = {
  roots: new WeakMap(),
  target: Symbol.for('_target'),
  parent: Symbol('_parent'),
  pkg: Symbol('_package'),
  load: Symbol.for('Arborist.Node._loadDeps'),
  explain: Symbol('_explain'),
  cached: Symbol('_explanation'),
  reload: Symbol('_reloadNamedEdges'),
}
