'use strict'

// Use the inventory's own iterator. Reset even disconnected components.
module.exports = tree => {
  for (const entry of tree.inventory.values()) {
    entry.resetDepFlags()
  }
}
