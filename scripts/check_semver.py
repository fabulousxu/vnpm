"""Compare with the semver library bundled at the pinned npm revision."""

from itertools import product

from check_data import check_values


def check_versions(npm, env, binary):
    cases = ["", "0", "0.0", "0.0.0", "1.2.3", "=1.2.3", "V1.2.3", "𐐀1.2.3",
             "==v 1.2.3", "vv1.2.3", "\ufeff1.2.3\u2000", "1.2.3\u00a0", "1.2.3\n-test",
             "1.2.3.4", "1.2.34.5", "1.2.33-.foo", "1.2.30.foo", "1.2.3-.0",
             "1.2.3-中文", "1.2.3-x_1", "1.2.3+💡", "1.2.3+0010", "1.2.3+abc+abc",
             "1.2.3-01.a", "1.2.3+build-1", "1.2.3-0.1+foo.007", " 1.0.0   ",
             "1.2.3-" + "a" * 250, "1.2.3+" + "a" * 251, "v" * 257 + "1.2.3",
             "1.2.3-" + "0" * 230, "1.2.3-" + "9" * 245, "1.2.3-" + "9" * 230 + "b"]
    for component in ["", "-1", "x", " 1", "+1", "01", "00001", "1.0", "9007199254740991",
                      "9007199254740992", "9007199254740993", "0" * 45]:
        cases += [component + ".0.0", "1." + component + ".0", "1.2." + component]
    cases += [lead + core + end for lead, core, end in product(
        ["", "v", "=v", " v ", "=", "==", "==v=v ", "\r\n", "  ", "x"],
        ["0.0.0", "1.2.03", "01.02.003", "1.2.30", "0.1.2"],
        ["", "-", "--", "rc.1", "-rc.1", "-rc..1", "-01", "0.2", "-01.0", "-0.0",
         "-foo-bar", "-.bad", "-a.3+b", "-a.03+build.002", "+", "+alpha.", "+-",
         "-1.2.03.4", "-20000000000000000.2", "-9007199254740991", "-x+y-z"])]
    check_values(npm, env, binary, "semver", cases, """
      const semver = require('semver')
      console.log(JSON.stringify(inputs.map(v => [false,true].map(loose => {
        const s = semver.parse(v,loose)
        return [semver.valid(v,loose), s && s.version + (s.build.length ? '+'+s.build.join('.') : ''),
          semver.clean(v,loose)]
      }))))
    """)
    versions = ["0.0.0", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta",
                "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "v1.0.0", "2.0.0",
                "1.0.1", "1.1.0", "0.0.0-0", "1.0.0-A", "1.0.0--", "1.0.0-a", "1.0.0-1",
                "1.0.0+001", "1.0.0+1", "1.0.0+foo", "1.0.0+foo.1", "1.0.0+bar.2",
                "1.0.0-alpha+01", "1.0.0-alpha+1", "9007199254740991.0.0"]
    # Two different spellings round to the same JS Number. The bundled comparator
    # stops at that position, even when later identifiers differ.
    versions += ["1.0.0-" + str(x) + "." + str(y)
                 for x in range(9007199254740989, 9007199254741000) for y in [1, 5, 9]]
    pairs = [a + "\n" + b for a, b in product(versions, repeat=2)]
    check_values(npm, env, binary, "semverOrder", pairs, r"""
      const s = require('semver')
      console.log(JSON.stringify(inputs.map(pair => {
        const [a,b] = pair.split('\n')
        return [s.compare(a,b), s.compareBuild(a,b)]
      })))
    """)
