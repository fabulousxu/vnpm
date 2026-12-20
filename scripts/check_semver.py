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


def check_increment(npm, env, binary):
    versions = [
        "0.0.0", "1.2.0", "1.2.3", "v1.0.0-dev", "1.2.0-0", "1.2.3-rc", "1.2.3-alpha.1.test",
        "1.2.3-beta.0.1", "1.2.3-beta.foo", "1.2.3-beta.012", "1.2.3-beta.2.dev.3+test",
        "1.2.3-1.next.4", "1.2.3-beta.foo.1", "1.2.3-9.9+001", "1.2.3-next.9007199254740991",
        "1.2.3-next.9007199254740990", "1.2.3-9007199254740992", "1.2.3-beta.1e2",
        "1.2.3-0.0.0", "01.02.03", "1.00.2test", "1.2.3+build", "9007199254740991.1.0", "x",
    ]
    operations = ["major", "minor", "patch", "premajor", "preminor", "prepatch", "pre",
                  "prerelease", "release", "bad", ""]
    identifiers = ["", "rc", "alpha", "beta", "beta.foo", "beta.2.dev", "1", "next", "09",
                   "0.0", "1.0", "9.9", "x-", "-", "foo..x", "+build", ".hi", "not ok", "🌷"]
    inputs = ["\n".join(t) for t in product(versions, operations, identifiers)]
    check_values(npm, env, binary, "semverInc", inputs, r"""
      const s = require('semver')
      console.log(JSON.stringify(inputs.map(row => {
        const [v, cmd, id] = row.split('\n')
        return [false,true].map(loose => [0,1,false].map(base => s.inc(v, cmd, {loose}, id, base)))
      })))
    """)


def check_coerce(npm, env, binary):
    cases = ["this is not a version", "this is a version tho: Release-1.2.3 candidate",
             "this is a prerelease version tho: Release-1.2.3-pre.1 candidate",
             "", "-1.0", "a123456789012345678.1.0", "1." + "2" * 17 + ".3", "🙂9.1"]
    cases += [a + b + c for a, b, c in product(
        ["", "v", "v9 x", "tag@", "a" + "3" * 19 + "-"],
        ["1", "01", "01.00.13", "1.2", "1.2.3", "1.2.3.4", "9007199254740992", "1.x"],
        ["", "+build", "-rc+build.1", "-beta.1", "-01", "-a.01", "-bad..x", "--x!", "-1b",
         "-rc.1+foo.02", "-a.b.2+xxx yz", "+..2", " - test", "+1+2", "-.foo", "-alpha-3."])]
    check_values(npm, env, binary, "semverCoerce", cases, """
      const s = require('semver')
      console.log(JSON.stringify(inputs.map(text => [false,true].map(loose =>
        [false,true].map(includePrerelease => {
          const v = s.coerce(text,{loose,includePrerelease})
          return v && v.version + (v.build.length ? '+' + v.build.join('.') : '')
        })))))
    """)


RANGE_ORACLE = r"""
  const semver = require('semver')
  console.log(JSON.stringify(inputs.map(input => {
    const [text, ...versions] = input.split('\0')
    return [false, true].map(loose => [false, true].map(includePrerelease => {
      const opts = {loose, includePrerelease}
      let range
      try { range = new semver.Range(text, opts) } catch { return null }
      return [range.range, versions.map(v => range.test(v)),
        semver.maxSatisfying(versions, text, opts), semver.minSatisfying(versions, text, opts)]
    }))
  })))
"""


def check_ranges(npm, env, binary):
    # Range normalization, testSet, and selection against the bundled semver.
    fixed = [
        "", " ", "*", "x", "||", "|| ||", "1 ||", "x || foo", "foo || >1", "foo || bar",
        ">=0.0.0", ">=v0.0.0", ">=0.0.0-0", "<0.0.0-0 || *", "<0.0.0-0 || <0.0.0-0",
        "<0.0.0-0 1.0.0", "* *", "1 1", "1.0.0 1.0.0", "* <2", "^1.2 || ^2.0.0",
        "^1.2.3-beta.1 || >=2.0.0-rc <2", ">=1.0.0-beta <2.0.0", ">=1.0.0 <2.0.0-beta",
        "v 1.2.3", "==1.2.3", "==1.2", "v=1.2", "1.2.3 - v2.3.4", "1.2.3 - 2.3.4 <3.0.0",
        "1.2 - 2 - 3", ">= 1.0.0   <  2.0.0", "~> 1.2.3", "1.2.3+build.1 <2",
        "^0.0.1-beta+build || 2.x", ">=1.2.3+build <1.3.0", "1.2.3 +bad", "1+test",
        "\t1.2.3\n||\r>= 2.3", "1\u00a0-\u00a02", "1.2.3.4", "1.2.33.4",
        "foo", "latest", "tag@1", "git+https://example.test/org", "broken 1.0.0",
        "1.0.0 broken", "1.0.0 || invalid", "1.0.0|2.0.0", "1.2.3+", ">=1, <2", "1.2.3 -",
        "1,2", "-1.2.3", "**", "><", "!=", "!=1.2.3", "~~1", "^~1.2.3", "1.0.0**",
        "1.0.0-" + "a" * 251, "1.0.0+" + "b" * 300, "1.0.0-" + "9" * 245, "1." * 100,
        "1.0.0-9007199254740992.1", ">1.0.0-9007199254740992.1", ">=1.0.0-0 <1.0.0",
    ]
    values = ["", "0", "1", "0.0", "0.1", "1.2", "0.0.0", "0.0.1", "0.2.3", "1.2.3",
              "1.2.3-beta.1", "1.2.3+foo", "1.2.3-a+build.1", "v1.2.3", "01.0.0", "00.02.03",
              "1.2.03", "1.2.3rc", "1.2.3-00", "1.2.3-", "1.2.3-.x", "1.2.3-0", "1.2.",
              "*", "x", "X", "1.*", "0.X", "1.x.x", "1.0.*", "x.x.x", "x.2", "*.3", "1.x.3",
              "1.2.x-rc.1", "1.2.*", "1.2.*-rc", "1.2.3*", "foo", "9007199254740991",
              "9007199254740992", "9007199254740992.1.0", "1.2.9007199254740991"]
    ranges = fixed + [op + v for op, v in product(
        ["", "=", "<", "<=", ">=", ">", "^", "~", "~>", ">= ", "< ", "= ", "~ ", "^ "], values)]
    edges = ["0", "0.0", "0.0.0", "0.0.1", "1", "1.2", "1.2.3", "1.2.x", "1.2.3-pre.1", "v1.2.3",
             "1.2.3+build", "2.3.4", "*", "x", "1.X", "01.2.3", "bad"]
    ranges += [a + op + b for a, b, op in product(edges, edges, [" - ", " || "])]
    ranges += [a + " " + b for a, b in product(
        [">=1", ">=1.2.3", ">=0.0.0", "=v1.2.3", ">=1.2.3-rc", "*", "^0", "bad", "<0.0.0-0"],
        ["<2", "<1.2.3", "<=1.2.3", "<=2.0.0-beta", ">=2", ">=1", "*", "1.2.x", "bad"])]
    versions = ["1.2.3+first", "1.2.3+second", "0.0.0-0", "0.0.0", "0.0.1-a", "0.0.1", "0.1.0",
                "0.2.3", "0.3.0", "1.0.0-alpha", "v1.0.0", "1.2.0-rc.1", "1.2.0", "1.2.3-0",
                "1.2.3-beta.1", "1.2.3-beta.2", "1.2.3-rc", "1.2.3", "1.2.4-pre", "1.2.4", "1.3.0",
                "2.0.0-beta", "2.0.0", "2.3.4", "3.0.0", "bad", "1.2", "01.02.03", "2.0.0rc"]
    cases = ["\0".join([text, *versions]) for text in ranges]
    ids = ["1.0.0-9007199254740992.1", "1.0.0-9007199254740993.5", "1.0.0-9007199254740992.9"]
    for text in ["*", "1.2.3", ">=1.0.0-0", "<1.0.0", "bad", "1.0.0-9007199254740993.5"]:
        for group in [[], ["bad"], ids, ids[::-1], ["v1.2.3", "1.2.3+sha"], versions[::-1]]:
            cases.append("\0".join([text, *group]))
    check_values(npm, env, binary, "semverRange", cases, RANGE_ORACLE)

    check_values(npm, env, binary, "semverRange", generated_ranges(), RANGE_ORACLE)


def generated_ranges():
    # Deterministic combinations of adjacent operators, invalid partial
    # versions, hyphens and wildcards. A fixed sequence reproduces each failure.
    import random
    rng = random.Random(2112)
    ops = ["", ">", "<", "=", "<=", ">=", "~", "^", "~>", "~ ", "^ ", ">= ", "< ", " = "]

    def atom():
        a = rng.choice(["0", "1", "1", "2", "01", "x", "*", "0", "2", "12"])
        b = rng.choice(["0", "1", "2", "3", "01", "x", "*", "X"])
        c = rng.choice(["0", "1", "2", "3", "01", "x", "*", "X"])
        body = rng.choice([a, a + "." + b, a + "." + b + "." + c])
        lead = rng.choice(["", "", "", "", "", "v", "=v", "=", "v ", "v", " = "])
        end = rng.choice(["", "", "", "", "", "-a", "-alpha.1", "-alpha", "-beta+build", "+a.b",
                          "-01", "-1", "-0.1", "+build", "pre", "-", "-x", "--a", "-0"])
        return lead + body + end

    def term():
        return rng.choice(ops) + atom()

    def branch():
        return rng.choice([term(), atom() + " - " + atom(), term() + " " + term()])

    return [rng.choice([term(), branch(), branch() + " || " + branch()]) for _ in range(6500)]
