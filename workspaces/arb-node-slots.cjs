'use strict'

// Private symbols are shared only across the pieces of Node. Link and
// other consumers use the corresponding global symbols where required.
module.exports = {
  parent: Symbol('_parent'),
  explain: Symbol('_explain'),
  cached: Symbol('_explanation'),
  reload: Symbol('_reloadNamedEdges'),
}
