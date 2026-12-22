'use strict'

// Each array is [field, ifTrue, ifFalse]. Only the selected branch may
// read a getter, call a method, or advance a mutable observation.
module.exports = (step, read) => {
  while (Array.isArray(step)) {
    step = read[step[0]]() ? step[1] : step[2]
  }
  return step
}
