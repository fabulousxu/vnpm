"""Extract fully decomposed scalars and relative combining order from Node."""

import json
import os
from pathlib import Path
import subprocess

from lowercase_data import ranges
from test_ports import guard


DATA = Path(__file__).resolve().parents[1] / "Vnpm/Data/NfkdData.lean"
# A nonzero class must reorder with at least one of two distinct nonzero
# classes (U+0334 and U+0345). Compare only scalars already in NFKD form.
# Sorting two adjacent nonstarters in both orders distinguishes equal
# classes from strictly ordered pairs, without depending on a host ICU ABI.
EXTRACT = r"""
const form = s => s.normalize("NFKD")
const decomposed = [], nonstarters = []
let scalarCount = 0
for (let n = 0; n <= 0x10ffff; n++) {
  if (n >= 0xd800 && n < 0xe000) continue
  const c = String.fromCodePoint(n)
  const mapped = form(c)
  if (mapped !== c) {
    if (n < 0xac00 || n > 0xd7a3) decomposed.push([n, Array.from(mapped, d => d.codePointAt(0))])
  } else if (form(c + "\u0334") !== c + "\u0334" || form("\u0345" + c) !== "\u0345" + c) {
    nonstarters.push(c)
  }
  scalarCount++
}
const cmp = (a, b) => form(a + b) !== a + b ? 1 : form(b + a) !== b + a ? -1 : 0
const ranks = []
let previous, rank = 0
for (const c of nonstarters.sort(cmp)) {
  if (!previous || cmp(previous, c) !== 0) ++rank
  ranks.push([c.codePointAt(0),rank])
  previous = c
}
ranks.sort(([a], [b]) => a - b)
console.log(JSON.stringify([process.versions.unicode, scalarCount, decomposed, ranks]))
"""


def extract(env):
    version, size, changed, ranks = json.loads(subprocess.check_output(
        guard([], ["node", "--no-global-search-paths", "-e", EXTRACT]), env=env, timeout=30))
    observed = size, len(changed), len(ranks), len(set(k for _, k in ranks))
    if observed != (1112064, 5914, 964, 55):
        raise AssertionError(("review decomposition and combining classes", observed))
    return version, changed, ranks


def compress(rows, linear):
    data = []
    for n, value in rows:
        if data:
            start, end, base = data[-1]
            offset = n - start if linear else 0
            if n == end + 1 and value == base + offset:
                data[-1] = start, n, base
                continue
        data.append((n, n, value))
    return data


def code_ranges(rows):
    chunks = {f"block{i}": rows[i:i + 500] for i in range(0, len(rows), 500)}
    parts = ["private " + ranges(name, chunk) for name, chunk in chunks.items()]
    parts.append("def codes : Array Interval := " + " ++ ".join(chunks))
    return "\n\n".join(parts)


def generate(data):
    version, changed, ranks = data
    codes, sequences = [], []
    for n, seq in changed:
        if not seq or len(seq) > 18:
            raise AssertionError(("invalid decomposition", n, seq))
        if len(seq) == 1:
            codes.append((n, seq[0]))
        else:
            codes.append((n, 0x110000 + len(sequences)))
            sequences.append(seq)
    lines = []
    for start in range(0, len(sequences), 6):
        chunk = [json.dumps(seq, separators=(",", ":")) for seq in sequences[start:start + 6]]
        lines.append("  " + ", ".join(chunk))
    contents = ",\n".join(lines)
    return f"""-- Generated from Node Unicode {version} by scripts/nfkd_data.py.
import Vnpm.Data.Lower

namespace Vnpm.JS.Nfkd

open Lower (Interval)

-- Scalars below 0x110000 map directly. Larger values index the expansion table.
{code_ranges(compress(codes, True))}

set_option maxRecDepth 8192 in
def expansions : Array (List Nat) := #[
{contents}]

-- Positive relative ranks of nonstarters following compatibility decomposition.
{ranges("ranks", compress(ranks, False))}

end Vnpm.JS.Nfkd
"""


def check_tables(env):
    data = extract(env)
    if DATA.read_text() != generate(data):
        raise AssertionError("Node NFKD tables differ from the checked-in Lean data")
    return data


if __name__ == "__main__":
    print(generate(extract({"PATH": os.environ["PATH"]})), end="")
