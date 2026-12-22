'use strict'

// Keep the lease identity private to the lock holder. A callback can
// request revalidation without access to the inode or the descriptor.
module.exports = new WeakMap()
