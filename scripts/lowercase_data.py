"""Reconstruct the default lowercase and final-sigma tables from the test Node."""

import json
import os
from pathlib import Path
import subprocess

from test_ports import guard


DATA = Path(__file__).resolve().parents[1] / "Vnpm/Data/LowerData.lean"
EXTRACT = r"""
const mapping = [], context = [], multiple = []
function record (rows, n, value, translated) {
  const prev = rows.at(-1)
  const offset = translated && prev ? n - prev[0] : 0
  if (prev && prev[1] + 1 === n && prev[2] + offset === value) prev[1] = n
  else rows.push([n, n, value])
}
for (let n = 0; n <= 0x10ffff; ++n) {
  if (n >= 0xd800 && n < 0xe000) continue
  const c = String.fromCodePoint(n)
  const lower = c.toLowerCase()
  if (lower !== c && n >= 128) {
    if ([...lower].length > 1) multiple.push([n, lower])
    else record(mapping, n, lower.codePointAt(0), true)
  }
  if (/\p{Case_Ignorable}/u.test(c)) record(context, n, 2, false)
  else if (/\p{Cased}/u.test(c)) record(context, n, 1, false)
}
console.log(JSON.stringify([process.versions.unicode, mapping, context, multiple]))
"""


def ranges(name, rows):
    lines = [f"def {name} : Array Interval := #["]
    cells = [f"⟨{a},{b},{v}⟩" for a, b, v in rows]
    for start in range(0, len(cells), 5):
        lines.append("  " + ", ".join(cells[start:start + 5]) + ("," if start + 5 < len(cells) else "]"))
    return "\n".join(lines)


def generate(env):
    version, mapping, context, multiple = json.loads(subprocess.check_output(
        guard([], ["node", "--no-global-search-paths", "-e", EXTRACT]), env=env, timeout=30))
    if multiple != [[0x130, "i\u0307"]]:
        raise AssertionError(("review lowercase expansions", multiple))
    return f"""-- Generated from Node Unicode {version} by scripts/lowercase_data.py.
namespace Vnpm.JS.Lower

structure Interval where
  first : Nat
  last : Nat
  base : Nat
  deriving Repr, Inhabited

-- Consecutive lowercase outputs starting at base. ASCII and U+0130 are handled separately.
{ranges("mapping", mapping)}

-- 1 for Cased, 2 for Case_Ignorable. Ignorable takes precedence when both hold.
{ranges("context", context)}

end Vnpm.JS.Lower
"""


def check_tables(env):
    if DATA.read_text() != generate(env):
        raise AssertionError("Node lowercase or case context differs from the compiled Unicode tables")


if __name__ == "__main__":
    print(generate({"PATH": os.environ["PATH"]}), end="")
