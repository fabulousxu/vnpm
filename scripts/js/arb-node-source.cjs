'use strict'

// Minimal outgoing-edge receiver for temporary requests in Node.satisfies.
// The integrated class constructs a full Node at this point.
module.exports = class Source {
  constructor ({ path }) {
    this.path = this.realpath = path
    this.package = {}
    this.root = this
    this.errors = []
    this.edgesOut = new Map()
  }

  addEdgeOut (edge) { this.edgesOut.set(edge.name, edge) }
  resolve () { return null }
}
