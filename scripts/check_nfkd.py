"""Default NFKD and case-insensitive Arborist keys, checked against the pinned Node."""

from check_data import check_values
from nfkd_data import check_tables


BLOCK = r"""
const rows = inputs.map(start => {
  let normalized = '', keys = '', widths = ''
  for (let n = Number(start); n < Number(start) + 4096; ++n) {
    if (n >= 0xd800 && n < 0xe000) continue
    const c = String.fromCodePoint(n)
    const form = c.normalize('NFKD')
    const key = form.toLowerCase()
    normalized += form
    keys += key
    widths += String.fromCodePoint(48 + [...form].length, 48 + [...key].length)
  }
  return [normalized, keys, widths]
})
console.log(JSON.stringify(rows))
"""

TEXT = r"""
console.log(JSON.stringify(inputs.map(s => {
  const form = s.normalize('NFKD')
  return [form, form.toLowerCase()]
})))
"""


def check_nfkd(npm, env, binary):
    _, changed, ranks = check_tables(env)
    blocks = [str(start) for start in range(0, 0x110000, 4096)]
    if len(blocks) != 272:
        raise AssertionError(len(blocks))
    for start in range(0, len(blocks), 68):
        check_values(npm, env, binary, "nfkdBlock", blocks[start:start + 68], BLOCK, deny_tcp=True)

    # An ASCII starter isolates each ordered pair. Compare both the actual
    # decompositions and the lowercased keys, including ties within one rank.
    marks = [chr(n) for n, _ in ranks]
    if len(set(marks)) != 964:
        raise AssertionError("incomplete combining character repertoire")
    pairs = ["".join("A" + left + right for right in marks) for left in marks]
    for start in range(0, len(pairs), 128):
        check_values(npm, env, binary, "nfkdText", pairs[start:start + 128], TEXT, deny_tcp=True)

    # Cover both sides of the expansion: preceding and following marks may
    # interact with the input, while a starter inside a decomposition splits runs.
    inputs = ["\u0315\u0301" + chr(n) + "\u0327\u0300Σ" for n, _ in changed]
    inputs.extend(["", "abc", "AbC", "@Ｆoo/Ｃ", "TΣ", "𝑨Σ", "İΣ", "ﬀΣ", "𐐀Σ",
                   "x" + "".join(reversed(marks)) * 12 + "Σ",
                   "\u0345\u0307\u0334" * 4096, "x\u0301\u0300" * 4096])
    if len(inputs) != 5926:
        raise AssertionError(len(inputs))
    check_values(npm, env, binary, "nfkdText", inputs, TEXT, deny_tcp=True)
    print(f"NFKD and key order: 1112064 scalars, {len(marks)**2} nonstarter pairs, "
          f"{len(inputs)} boundary and long strings match.")
