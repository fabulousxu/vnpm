"""Replay the display load boundary and all Display.clean input kinds."""

from itertools import product
import json

from check_data import check_values
from reference import BIN


def clean_inputs():
    # test/lib/utils/display.js "Display.clean", in source order. Keep
    # undefined and NaN distinct from null across the JSON test channel.
    yield from ({"value": 477}, {"value": None}, {"type": "nan"}, {"value": True},
                {"type": "undefined"}, {"value": "🚀"})
    for middle in ["\x00", "\x07", "\x1b", "\x1e", "\x1f", "\x7f",
                   "\x80", "\x87", "\x9e", "\x9f", "\t", "\n", "\v", "\r",
                   "\x1b[38;5;254m", "\x1b[m", "\x1b[2A", "\x9b[2A", "\x9decho goodbye\x9c"]:
        yield {"value": f"hello{middle}world"}
    yield {"value": {"test": "object"}}
    for row in ({"type": "nan"}, {"value": None}, {"value": 477},
                {"value": {"custom": "rend\x00ering"}}, {"value": "custom\x00rendering"},
                {"type": "undefined"}):
        yield dict(row, custom=True)
    yield {"value": "hello\xc2\x9bworld"}


def sequences():
    # Compare each observable write boundary, including the two empty
    # responses before load, the first flush and a redundant second flush.
    yield [dict(op="buffer", value="Message 1"), dict(op="standard", value="Message 2"),
           dict(op="load"), dict(op="flush")]
    for ops in product(("buffer", "standard"), repeat=4):
        actions = [dict(op=op, value="message " + str(i), custom=bool(i % 2))
                   for i, op in enumerate(ops)]
        yield [*actions[:2], dict(op="load"), *actions[2:], dict(op="flush"), dict(op="flush")]
    rows = list(clean_inputs())
    if len(rows) != 33:
        raise AssertionError("incomplete Display.clean input list")
    for row in rows:
        yield [dict(op="load"), dict(row, op="standard")]
        yield [dict(row, op="buffer"), dict(op="load")]


ORACLE = r"""
const Display = require('./lib/utils/display.js')
const { inspect } = require('node:util')
const { output } = require('proc-log')

class Custom {
  constructor (v) { this.v = v }
  [inspect.custom] () { return this.v }
}

async function run (sequence) {
  let body = ''
  const chunks = []
  const display = new Display({
    stdout: { write (s) { body += s } },
    stderr: { write (s) { throw new Error('unexpected stderr: ' + s) } },
  })
  try {
    for (const item of sequence) {
      const v = item.type === 'nan' ? NaN : item.type === 'undefined' ? undefined : item.value
      if (item.op === 'load') {
        await display.load({
          heading: 'npm', loglevel: 'notice', json: false, progress: false,
          stderrColor: false, stdoutColor: false, timing: false, unicode: false,
        })
      } else if (item.op === 'flush') {
        output.flush()
      } else {
        output[item.op](item.custom ? new Custom(v) : v)
      }
      chunks.push(body)
      body = ''
    }
    return chunks
  } finally {
    display.off()
  }
}

;(async () => {
  const results = []
  for (const item of inputs) results.push(await run(JSON.parse(item)))
  process.stdout.write(JSON.stringify(results))
})().catch(e => { console.error(e); process.exitCode = 1 })
"""


def check_display_output(npm, env):
    inputs = [json.dumps(events, ensure_ascii=False) for events in sequences()]
    if len(inputs) != 83:
        raise AssertionError("incomplete output sequences")
    check_values(npm, env, BIN / "dataProbe", "displayOutput", inputs, ORACLE, deny_tcp=True)
