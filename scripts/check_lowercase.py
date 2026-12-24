"""Unicode behavior used by validate-npm-package-name and configuration keys."""

from itertools import product
import json
import subprocess

from check_data import check_values
from lowercase_data import check_tables
from test_ports import guard


def check_lowercase(npm, env, binary):
    check_tables(env)
    blocks = [str(n) for n in range(0, 0x110000, 4096)]
    check_values(npm, env, binary, "lowerBlock", blocks, r"""
      let total = 0
      const rows = inputs.map(start => {
        let mapped = '', context = '', widths = ''
        for (let n = Number(start); n < Number(start) + 4096; ++n) {
          if (n >= 0xd800 && n < 0xe000) continue
          const c = String.fromCodePoint(n)
          const lower = c.toLowerCase()
          mapped += lower
          widths += String([...lower].length)
          context += /\p{Case_Ignorable}/u.test(c) ? '2' : /\p{Cased}/u.test(c) ? '1' : '0'
          total++
        }
        return [mapped, context, widths]
      })
      if (total !== 1112064) throw new Error('incomplete unicode scalar coverage')
      console.log(JSON.stringify(rows))
    """, deny_tcp=True)
    sides = ("", "a", "Α", "Σ", "ς", "İ", "中", "0", " ", "_", "𐐀", "\u0345")
    # U+0345 is both Cased and Case_Ignorable. Consecutive marks must not
    # replace the state of the nearest non-ignorable character.
    marks = ("", "\u0301", "\u0345", "'", ".\u200d", "\u0301\u00ad\ufe0f")
    strings = [a + left + "Σ" + right + b for a, b, left, right in product(sides, sides, marks, marks)]
    strings += ["Σ" * 4096, "A" + "\u0301" * 8192 + "Σ" + "\u0345" * 8192,
                "aΣ" + "\u0345" * 8192 + "z", "İKΣσς" * 1000]
    check_values(npm, env, binary, "lowerText", strings, """
      console.log(JSON.stringify(inputs.map(s => s.toLowerCase())))
    """, deny_tcp=True)
    names = json.loads(subprocess.check_output(guard([], [
        "node", "--no-global-search-paths", "-e", r"""
          const modules = require('validate-npm-package-name/lib/builtin-modules.json')
          const names = [...modules, ...modules.map(x => x.toUpperCase()),
                         ...modules.map(x => x.replaceAll('k', 'K'))]
          for (let n = 0; n <= 0x10ffff; ++n) {
            if (n >= 0xd800 && n < 0xe000) continue
            const c = String.fromCodePoint(n)
            if (c !== c.toLowerCase()) names.push(c, 'lib-' + c, '@org/' + c + '-*', '@' + c + '/z')
          }
          console.log(JSON.stringify([...new Set(names)]))
        """]), cwd=npm, env=env, timeout=30))
    if len(names) != 6099 or len(strings) != 5188:
        raise AssertionError(("Unicode input coverage", len(names), len(strings)))
    check_values(npm, env, binary, "packageName", names, """
      const validate = require('validate-npm-package-name')
      console.log(JSON.stringify(inputs.map(s => {
        const v = validate(s)
        return [v.validForOldPackages, v.validForNewPackages, v.errors || [], v.warnings || []]
      })))
    """, deny_tcp=True)
