"""Replay exact display writes against npm with a deterministic timer queue."""

from itertools import product
import json
from random import Random

from check_data import check_values


ORACLE = r"""
    const { createRequire } = require('node:module')
    const filename = require.resolve('./lib/utils/display.js')
    const file = require('node:fs').readFileSync(filename, 'utf8')
    // Read the unexported class from the same lexical environment. No
    // substitutions in the implementation or writes to the export.
    let slot, now
    const schedule = repeating => (fn, delay) => {
      if (slot) throw new Error('overlapping display timers')
      slot = {
        due: now + delay, delay, fn, repeating,
        unref () {},
        refresh () { this.due = now + this.delay },
      }
      return slot
    }
    const cancel = handle => {
      if (handle && handle !== slot) throw new Error('unknown display timer')
      if (handle) slot = undefined
    }
    const Progress = require('node:vm').runInNewContext(file + '\nProgress', {
      module: { exports: {} }, require: createRequire(filename),
      Date: { now: () => 1000000 + now },
      setTimeout: schedule(false), setInterval: schedule(true),
      clearInterval: cancel, clearTimeout: cancel,
    }, { filename })
    const replay = row => {
      const [unicode, events] = JSON.parse(row)
      let text
      const stream = {
        cursorTo (n) { if (n !== 0) throw new Error('column'); text += '\x1b[1G' },
        clearLine (n) { if (n !== 1) throw new Error('direction'); text += '\x1b[0K' },
        write (s) { text += s },
      }
      const p = new Progress({stream})
      now = 0
      p.load({enabled: true, unicode})
      const rows = events.map(([ms, event]) => {
        if (ms < now) throw new Error('backwards clock')
        now = ms
        text = ''
        switch (event) {
          case 'tick':
            if (slot && slot.due <= now) {
              const task = slot
              if (slot.repeating) slot.due = now + slot.delay
              else slot = undefined
              task.fn()
            }
            break
          case 'write': p.write(() => stream.write('W')); break
          case 'pause':
          case 'close': p.off(); break
          case 'resume': p.resume(); break
          default: throw new Error(event)
        }
        return [text, slot?.due ?? null]
      })
      if (slot) throw new Error('timer outlived display')
      return rows
    }
    console.log(JSON.stringify(inputs.map(replay)))
"""


def sequences():
    # lib/utils/display.js Progress and its handlers. Explicit times on
    # both sides of every timeout, including a write before a due callback.
    for unicode in (False, True):
        period = 80 if unicode else 130
        gaps = [0, 1, period-1, period, period+1, 199, 200, 201, 600]
        for first, later, final in product(gaps, repeat=3):
            t, end = first + later, first + later + final
            yield unicode, [(first, "tick"), (t, "write"), (t, "tick"), (end, "tick"),
                            (end, "write"), (end, "close")]
            yield unicode, [(first, "tick"), (first, "pause"), (t, "tick"), (t, "write"), (t, "resume"),
                            (end, "write"), (end, "tick"), (end, "close")]
        yield unicode, [(200 + n * period, "tick") for n in range(40)] + [(10000, "close")]
        rand = Random(482813)
        for _ in range(400):
            events = []
            at = 0
            paused = False
            for _ in range(40):
                at += rand.choice(gaps)
                kind = rand.choice(["tick", "tick", "write", "write", "resume" if paused else "pause"])
                if kind in ("pause", "resume"):
                    paused = not paused
                events.append((at, kind))
            yield unicode, [*events, (at, "close")]


def check_spinner(npm, env, binary):
    rows = [json.dumps(seq) for seq in sequences()]
    check_values(npm, env, binary, "spinner", rows, ORACLE, deny_tcp=True)
