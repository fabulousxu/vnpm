"""Validate the public JavaScript surface and stdin/stdout framing."""

import json
import subprocess

from reference import BIN, ROOT
from test_ports import guard


VALUES = r"""
const assert = require('node:assert/strict')
const cp = require('node:child_process')
const reference = require('libnpmfund')
const spawn = cp.spawnSync
let observed = 0
const secret = 'private-opaque-value'
process.env.VNPM_PRIVATE_INPUT = secret
cp.spawnSync = function (binary, argv, opts) {
  assert.equal(binary, process.argv[2])
  assert.deepEqual(argv, [])
  assert(!opts.input.includes(secret))
  assert(!JSON.stringify(opts.env).includes(secret))
  observed++
  return spawn(binary, argv, opts)
}
const subject = require(process.argv[1])
const record = Object.freeze({type:'support', url:'https://a:' + secret + '@example.test/hi', extra:secret})
const custom = { toString: () => 'https://example.test/ok', toJSON () { throw Error('no cloning') } }
const cycle = {url:'http://example.org'}
cycle.self = cycle
const sparse = new Array(6)
sparse[1] = undefined
sparse[4] = 'https://example.test'
const values = [
  null, undefined, true, false, NaN, 0, -0, 1, 2n, '', '\uD800', 'ftp://example.test',
  'http://', 'file:///tmp', 'https://:443', 'http://[::1]', 'https:example.org',
  'HTTP://a:65536', 'https://%FF', 'http://0x7F.1/', 'https://x.test/ä 中文',
  {}, {url:null}, {url:['http://a']}, /abc/, new URL('https://example.test'),
  () => 1, Symbol('s'), custom, record, cycle, [], sparse, [cycle, record], [sparse],
  ['https://ok', 'bad'], Object.create(null), {get url () {throw Error('bad lookup')}},
  {[Symbol.isConcatSpreadable]: true, length:1, 0:'shorthand'},
]
let count = 0
function check (input) {
  const wanted = reference.normalizeFunding(input)
  const actual = subject.normalizeFunding(input)
  assert.deepStrictEqual(actual, wanted)
  if (Array.isArray(input)) {
    assert.notStrictEqual(input, actual)
    input.forEach((value, index) => {
      if (typeof value !== 'string') {
        assert.strictEqual(actual[index], value)
      }
    })
  } else if (wanted === input) {
    assert.strictEqual(actual, input)
  }
  assert.strictEqual(subject.isValidFunding(input), reference.isValidFunding(input))
  count++
}
values.forEach(check)
for (const v of values) {
  for (const w of [record, '', undefined, sparse]) {
    check([v, w])
    check([w, v])
  }
}
for (const api of [reference, subject]) {
  let visits = 0
  const tricky = ['bad']
  Object.defineProperty(tricky, 1, { get () { visits++; return 'http://unused.example' } })
  assert.equal(api.isValidFunding(tricky), false)
  assert.equal(visits, 0)
  assert.equal(api.isValidFunding([['https://a']]), false)
}
assert(observed > count * 2)
process.stdout.write(JSON.stringify([count,observed]))
"""


def framed(npm, env):
    def run(raw, expected):
        p = subprocess.run(guard([], [BIN / "vnpm-api"]), cwd=npm, env=env,
                           input=raw, capture_output=True, check=True, timeout=40)
        if p.stderr or p.stdout != expected:
            raise AssertionError((len(raw), raw[:60], p.stdout[:250], p.stderr[:250]))

    def failure(code, message):
        return json.dumps(["vnpm/1", False, {"name": "Error", "message": message,
                                            "code": code, "details": {}}], separators=(",", ":")).encode()

    errors = [b"", b"\x80", b"null", b'"vnpm/1"', b'["vnpm/2","secret",1]', b'["vnpm/1",null,null]',
              b'["vnpm/1","fund.normalizeFunding",[]]', b'["vnpm/1","fund.isValidFunding",null]',
              b'["vnpm/1","fund.isValidFunding",[false,true,[["other","http:",1]]]]',
              b'["vnpm/1","fund.isValidFunding",[true,true,["bad"]]]', b"[]\n[]",
              b'["vnpm/1","other",null,"extra"]', b'["vnpm/1","\xc0\xaf",null]']
    for raw in errors:
        run(raw, failure("EAPIPROTOCOL", "Invalid vnpm API request"))
    run(b'["vnpm/1","secret",null]', failure("EAPIMETHOD", "Unknown vnpm API operation"))
    run(b"x" * (64 * 1024 * 1024 + 1), failure("EAPISIZE", "vnpm API frame too large"))
    header = b'["vnpm/1","fund.isValidFunding",[true,true,['
    row = b'["string","https:",true]'
    run(header + b",".join([row] * 5000) + b']]]', b'["vnpm/1",true,true]')
    run(header + b",".join([row] * 5000) + b',["array","https:",true]]]]', b'["vnpm/1",true,false]')
    return len(errors) + 4


def check_api_values(npm, env):
    values = ROOT / "workspaces/libnpmfund/lib/values.js"
    cmd = ["node", "--no-global-search-paths", "-e", VALUES, values, BIN / "vnpm-api"]
    result = subprocess.run(guard([], cmd), env=env, cwd=npm, capture_output=True, timeout=90)
    if result.returncode or result.stderr:
        raise AssertionError((result.returncode, result.stdout, result.stderr))
    count, calls = json.loads(result.stdout)
    if count != 351:
        raise AssertionError((count, calls))
    frames = framed(npm, env)
    print(f"JS funding values: {count} pairs, {calls} native calls and {frames} protocol probes.")
