"""lib/commands/pkg.js reads, clones and edits JS number-valued fields."""

from itertools import product
from random import Random

from check_cli import Case, check_cases
from check_data import check_values


TOKENS = ("0", "1.29999999999999999", "-1.2345678901234567", "9007199254740993", "-9007199254740997",
          "1.7976931348623157e308", "1.8e308", "1e999999", "1e-4000", "-1e-4000", "-0", "-0.00", "-0e9",
          "4.941e-324", "1000000000000000128", "1.0000000000000001", "1.23e-12", "7.62939453125e-6")


def manifest_tokens():
    yield from TOKENS
    for raw in ("NaN", "Infinity", "+1", "1.e4", "01", "-.8", "1E+-9", "3e", "0.3e-",
                "1e9.1", "--1", "09e350", "1e999999x", "0e999_1", " [1,2,] ", "{}", "null"):
        yield raw
    for sign, e, suffix in product(("", "-"), ("e+", "E-"), ("", "a", ".2")):
        yield sign + "1" + e + "9" * 8192 + suffix
    yield "0." + "0" * 4096 + "12345e4097"
    yield "12345" + "0" * 4096 + "e-4097"
    for p, m in product(range(-325, 311), ("1", "-5", "9999999999999999")):
        yield f"{m}e{p}"
    # Exact midpoints, including the boundary of normal and subnormal
    # numbers, and a single decimal unit on each side.
    for k in (1, 2, 24, 52, 53, 54, 100, 1022, 1074, 1075):
        for coefficient in (1, 3, 2**52 - 1, 2**53 - 1, 2**53 + 1, 2**53 + 3):
            for delta in (-1, 0, 1):
                yield f"{coefficient * 5**k + delta}e-{k}"
    for delta in range(-4, 5):
        yield str(2**1024 - 2**970 + delta)
    rng = Random(1075)
    for _ in range(2048):
        digits = rng.randrange(1, 180)
        coefficient = str(rng.randrange(10**(digits-1), 10**digits))
        cut = rng.randrange(1, digits + 1)
        token = coefficient if cut == digits else coefficient[:cut] + "." + coefficient[cut:]
        yield f'{{"n":[{token}e{rng.randrange(-330, 311)-cut},-{token}],"s":"{token}"}}'


def check_manifest_numbers(npm, env, binary):
    check_values(npm, env, binary, "manifestJson", list(manifest_tokens()), """
        console.log(JSON.stringify(inputs.map(text => {
          try {
            const value = JSON.parse(text)
            return [JSON.stringify(value), JSON.stringify(value, null, 2)]
          } catch (error) {
            if (!(error instanceof SyntaxError)) throw error
            return null
          }
        })))
    """, deny_tcp=True)


def check_pkg_numbers(npm, binary, isolated_env):
    cases = []
    path = "project/package.json"
    root = '{"name":"num-test","version":"1.0.0"'
    for token in TOKENS:
        data = root + ',"x":' + token + ',"nested":{"y":[' + token + ']}}'
        for args in [["get", "x"], ["get", "x", "--json"], ["get", "nested"], ["get", "nested", "--json"],
                     ["set", "note=other"], ["set", "--json", "note=" + token], ["delete", "nested"], ["fix"]]:
            cases.append(Case(["pkg", *args], files={path: data}))
    for raw in ["1e+", "truex", "1e999999x", "-.7", "1.e-3", "[1e-]"]:
        cases.append(Case(["pkg", "set", "--json", "x=" + raw], files={path: root + "}"}))
    workspaces = {path: root + ',"workspaces":["packages/*"]}'}
    for name, token in (("low", "5e-325"), ("high", "9007199254740993")):
        workspaces["project/packages/" + name + "/package.json"] = (
            '{"name":"' + name + '","version":"1.0.0","x":' + token + '}')
    for args in [["get", "x"], ["get", "--json"], ["set", "--json", "y=1.29999999999999999"]]:
        cases.append(Case(["pkg", *args, "--workspaces"], files=workspaces))
    check_cases("pkg manifest numbers", cases, npm, binary, isolated_env)
