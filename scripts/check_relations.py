"""Compare the range operators used by Arborist selectors and peer constraints."""

from itertools import product
from check_data import check_values


def check_relations(npm, env, binary):
    choices = ["", "*", "0", "^0.0.1-0", "0.1.0", "0.1", "1", "1.x", "2.1", "2", "^1.2.3",
               "~1.2.3", "^1.2.3-beta.2", "1.2.3 - 3.0.0", "1 || 2", "0 || >3.0.0", "1.2.3+foo",
               ">=1.2.3 <2.0.0", ">1.2.3 <=2.0.0", ">=1.2.3 <=1.2.3", ">1.2.3 <1.2.3",
               "<1.2.3 >1.2.3 || 2", "2 || <1.2.3 >1.2.3", "1.2.3 >0.0.0", "1.0.0 2.0.0",
               "<0.0.0-0", "1.2.3-beta.2", ">=1.2.3-beta.2 <1.2.3", ">=0.0.0-0", "nope"]
    choices += [op + v for op, v in product(["", "<", ">", "<=", ">="],
                                            ["0.0.0", "1.2.3-0", "1.2.3-rc.1", "1.2.3", "2.0.0", "3.4.5"])]
    pairs = [a + "\n" + b for a, b in product(choices, repeat=2)]
    check_values(npm, env, binary, "semverRelations", pairs, r"""
      const s = require("semver")
      console.log(JSON.stringify(inputs.map(pair => {
        const [a, b] = pair.split("\n")
        return [false, true].map(includePrerelease => {
          const opts = {includePrerelease}
          if (!s.validRange(a, opts) || !s.validRange(b, opts)) return null
          return [s.intersects(a,b,opts), s.subset(a,b,opts),
                  s.valid(a) && s.gtr(a,b,opts), s.valid(a) && s.ltr(a,b,opts)]
        })
      })))
    """)
