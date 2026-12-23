"""Generate Unicode property bands for IDN labels from the pinned Node runtime.

The records describe single code points and Unicode composition pairs, never
complete URL spellings. The Lean implementation performs the actual mapping,
normalization, label checks and Punycode conversion.
"""

import base64
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from reference import ROOT, isolated_env

TABLE = ROOT / "Vnpm/Data/IdnaData.lean"

QUERY = r"""
const {domainToUnicode} = require('node:url')
const scalar = String.fromCodePoint
const numbers = s => Array.from(s, ch => ch.codePointAt(0))
const nfd = s => s.normalize('NFD')
const nfc = s => s.normalize('NFC')
const scalarCount = 0x110000
const mark = /^\p{M}$/u
const join = '\u200c'
const virama = '\u094d'

// Measure the ordering of combining classes. U+0345 and U+0334 have
// opposite extremes, so a starter between them prevents reordering.
const combining = []
for (let n=0; n<scalarCount; ++n) {
  const c = scalar(n)
  if (mark.test(c) && nfd(c) === c) {
    const probe = '\u0345' + c + '\u0334'
    if (nfd(probe) !== probe) combining.push(c)
  }
}
const compare = (a,b) => nfd(a+b) !== a+b ? 1 : nfd(b+a) !== b+a ? -1 : 0
combining.sort(compare)
const rank = new Map()
let previous, current = 0
for (const c of combining) {
  if (!previous || compare(previous,c) !== 0) current++
  rank.set(c,current)
  previous = c
}
if (!rank.get(virama) || current >= 256) throw Error('unexpected combining classes')

// Probe a single Unicode scalar between non-composing separators.
// No package names, npm input, or DNS lookups are involved.
const middle = (left,c,right) => {
  const s = domainToUnicode(left+c+right)
  if (!s.startsWith(left) || !s.endsWith(right)) return null
  return s.slice(left.length, -right.length)
}
const valid = s => !!domainToUnicode(s+'.invalid')
const expansions = [0,0,0]  // identity, disallowed, ignored
const indices = new Map()
function index(c, text) {
  if (text === null) return 1
  if (!text) return 2
  const value = text
  if (c === value) return 0
  const found = indices.get(value)
  if (found !== undefined) return found
  const at = expansions.length
  const seq = numbers(value)
  indices.set(value,at)
  expansions.push(seq.length, ...seq)
  return at
}

const bands = []
const pairs = []
for (let n=0; n<scalarCount; ++n) {
  const c = scalar(n)
  const hangul = 0xac00 <= n && n < 0xd7a4
  const decomposition = hangul ? c : nfd(c)
  if (decomposition !== c && nfc(decomposition) === c) {
    const seq = Array.from(decomposition)
    const last = seq.pop()
    const left = nfc(seq.join(''))
    if (Array.from(left).length !== 1) throw Error('invalid composition pair')
    pairs.push([left.codePointAt(0), last.codePointAt(0), n])
  }

  let latin = null, rtl = null
  if (n < 128) {
    latin = c.toLowerCase()
    if (/^[0-9!$&'()*+,\-.;=_~"{}`]$/.test(c)) rtl = c
  } else if (c === join || c === '\u200d') {
    latin = rtl = c
  } else if (!/^\p{Cn}$/u.test(c) && !(0xd800 <= n && n <= 0xdfff)) {
    latin = middle('-',c,'-.invalid')
    rtl = middle('א-',c,'-א.invalid')
  }

  const value = latin ?? rtl
  let cls = 0  // ordinary, R/AL, AN, EN, allowed middle, allowed end, nonspacing
  let joining = 0
  if (value === c && rtl !== null) {
    if (latin === null) cls = valid(c+'א') ? 1 : 2
    else if (n < 128) cls = /^\d$/.test(c) ? 3 : 4
    else if (!valid('א-'+c)) cls = valid('א'+c) ? 6 : 4
    else cls = valid('א'+c+'١') ? 5 : 3
    // Measure how a character joins on each side of U+200C.
    if (n >= 128 && cls === 1) {
      if (valid(c+join+'ب')) joining |= 1
      if (valid('ب'+join+c)) joining |= 2
    }
  }
  const flags = (rank.get(c) || 0) + 256 * (Number(mark.test(c)) + 2*cls + 16*joining)
  const action = index(c, value)
  const decomp = index(c, decomposition)
  if (bands.length === 0 || bands.at(-3) !== flags || bands.at(-2) !== action || bands.at(-1) !== decomp)
    bands.push(n,flags,action,decomp)
}
pairs.sort((a,b)=>a[0]-b[0] || a[1]-b[1])
process.stdout.write(JSON.stringify([process.versions.unicode, process.versions.ada,
  rank.get(virama), bands, expansions, pairs.flat()]))
"""


def encode(data):
    return base64.b64encode(b"".join(x.to_bytes(3, "big") for x in data)).decode("ascii")


def check_url_data(env, write=False):
    result = subprocess.run(["node", "--no-global-search-paths", "-e", QUERY],
                            env=env, cwd=ROOT, check=True, capture_output=True, timeout=40)
    unicode, ada, virama, bands, expansions, pairs = json.loads(result.stdout)
    starts = bands[::4]
    keys = list(zip(pairs[::3], pairs[1::3], strict=True))
    if (len(bands) % 4 or not starts or starts[0] != 0 or starts[-1] >= 0x110000 or
            starts != sorted(set(starts)) or not keys or keys != sorted(set(keys)) or
            len(pairs) % 3 or not 1 <= virama < 256):
        raise AssertionError("invalid IDNA property bands or composition pairs")
    for i in set(bands[2::4] + bands[3::4]) - {0, 1, 2}:
        if i >= len(expansions) or i+expansions[i] >= len(expansions):
            raise AssertionError(("invalid IDNA expansion", i))
    source = f"""-- Generated by scripts/check_url_data.py from Node Unicode {unicode}, Ada {ada}.
-- Big-endian 24-bit values in Base64. See Vnpm/Data/Idna.lean for the layout.
namespace Vnpm.Idna.Data

def virama : Nat := {virama}

def bands := "{encode(bands)}"

def expansions := "{encode(expansions)}"

def pairs := "{encode(pairs)}"

end Vnpm.Idna.Data
"""
    if write:
        TABLE.write_text(source)
    if TABLE.read_bytes() != source.encode():
        raise AssertionError(f"URL data differs from Node Unicode {unicode}, Ada {ada}")
    print(f"URL data: 1,114,112 code points, {len(starts)} bands, {len(keys)} composition pairs.")


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--write"]):
        raise SystemExit("usage: check_url_data.py [--write]")
    with tempfile.TemporaryDirectory(prefix="vnpm-idna-") as td:
        check_url_data(isolated_env(Path(td)), sys.argv[1:] == ["--write"])
