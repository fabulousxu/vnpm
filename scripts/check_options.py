"""Compare typed command-line entries with @npmcli/config on the pinned tree.

Exercise every command option reference as well as configuration keys that
do not occur in command help. Only Config.loadDefaults and Config.loadCLI
are invoked. No files or accounts named by those flags are opened.
"""

from concurrent.futures import ThreadPoolExecutor
import json
import subprocess

from check_data import json_equal
from help_data import metadata
from test_ports import guard

ORACLE = r"""
const Config = require('@npmcli/config')
const options = require('@npmcli/config/lib/definitions')
const inputs = JSON.parse(require('node:fs').readFileSync(0,'utf8'))
function parse(args) {
  const c = new Config({...options, npmPath:process.cwd(), warn:false,
    argv:['node','npm',...args]})
  const invalid = []
  const events = []
  const listener = (level, title, ...args) => {
    if (level === 'warn' && title === 'invalid config') {
      invalid.push([title,...args].join(' '))
      events.push([title,...args])
    }
  }
  c.loadDefaults()
  process.on('log',listener)
  try {
    c.loadCLI()
    const data = c.data.get('cli').data
    const warnings = c.getUnknownPositionals().map(
      s => '"' + s + '" is being parsed as a normal command line argument.')
    const defaults = c.data.get('default').data
    const inherited = Object.fromEntries(['globalconfig','global-ignore-file'].map(k =>
      [k, Object.getOwnPropertyDescriptor(defaults,k).value ?? null]))
    return {remain:c.parsedArgv.remain, cooked:c.parsedArgv.cooked, warnings, invalid, events, inherited, keys:Object.keys(data), values:data, serialized:JSON.stringify(data)}
  } catch (e) {
    if (e.code !== 'EUNKNOWNCONFIG') throw e
    return {error:e.message}
  } finally {
    process.off('log',listener)
  }
}
console.log(JSON.stringify(inputs.map(parse)))
"""

# Choose a value independently of the Lean type and domain tables.
VALUES = {
    "access": "public", "allow-directory": "root", "allow-file": "none",
    "allow-git": "all", "allow-remote": "root", "also": "dev", "audit-level": "moderate",
    "auth-type": "web", "before": "2024-02-29T12:30:00.123Z", "browser": "viewer",
    "color": "always", "https-proxy": "https://test.invalid", "include": "dev",
    "init-author-url": "https://test.invalid/person", "init.author.url": "https://test.invalid",
    "init-version": "v2.3.4", "init.version": "1.0.0", "install-strategy": "linked",
    "local-address": "127.0.0.1", "location": "project", "lockfile-version": "3",
    "loglevel": "silly", "omit": "peer", "only": "production", "proxy": "http://test.invalid",
    "registry": "https://test.invalid/path?a=b", "replace-registry-host": "never",
    "sbom-format": "spdx", "sbom-type": "application", "umask": "0027",
    "packages-and-scopes-permission": "read-write", "orgs-permission": "no-access",
}


def cases(npm, env):
    raw = metadata(npm, env)
    flags = {flag[0]: flag for flag in raw["flags"]}
    types = json.loads(subprocess.check_output(
        ["node", "--no-global-search-paths", "-e", """
        const {definitions} = require('@npmcli/config/lib/definitions')
        console.log(JSON.stringify(Object.fromEntries(Object.entries(definitions).map(([k,d])=>{
          const t = [d.type].flat()
          return [k, [t.includes(Boolean), t.includes(Number), t.includes(require('node:path'))]]
        }))))"""], env=env, cwd=npm, timeout=30))
    if list(types) != raw["configKeys"]:
        raise AssertionError("inconsistent config definitions")
    for parent, key, *row in raw["docs"]:
        commands = [parent, key] if parent else [key]
        for ref in row[2] or []:
            _, name, _, _, short, aliases, _, _, boolean = flags[ref]
            value = VALUES.get(name, "true" if boolean else "42")
            yield [*commands, "--" + name + "=" + value, "argument", "--", "--json"]
            yield [*commands, "--" + name, value, "argument", "--", "--no-save"]
            if boolean:
                yield [*commands, "--no-" + name, "argument"]
            for alias in aliases:
                yield [*commands, "--" + alias + "=" + value]
            if short:
                yield [*commands, "-" + short, value]
    for key, (boolean, numeric, path) in types.items():
        arg = "--" + key
        value = VALUES.get(key, "false" if boolean else "42" if numeric else
                           "~/demo/../path" if path else "hello=world")
        yield ["config", "list", arg + "=" + value]
        yield [arg, value, "ls"]
        yield ["config", arg, value, "--tag=sample", arg + "=" + value, "get"]
        yield ["config", arg]
        yield ["config", "--no-" + key]
        for other in ("null", "false", "true", "", "invalid-value"):
            yield [arg + "=" + other, "config"]
    for date in ("2024-02-29", "2020-04-20T01:00:00Z", "2019-03-14T12:34:56.0999+03:00",
                 "1970-01-01T00:00:00.000Z", "1969-12-31T23:59:59.999Z"):
        yield ["view", "--before=" + date, "pkg"]


    for key in raw["configKeys"]:
        for value in ("  true ", "  false ", "01", "-1", "--tag", "--", "3.50", "-0", "0x10",
                      "NaN", "Infinity", "undefined", "\u00a0word\u00a0", "./x/../y", "~/",
                      "0.00001", "2023-09-01", "2e+1"):
            yield ["config", "list", "--" + key + "=" + value, "tail"]
        yield ["config", "--" + key + "=1", "--" + key + "=2", "--" + key + "=null", "get"]
    for key in ("depth", "fetch-retries", "browser", "umask", "tag", "location", "json", "yes"):
        for value in (
            "0x00", "0x10", "0X9a", "0o17", "0b0101", "0xff", "0x", "0b2", "0o9", "+3", "+0.01",
            "-0.5", "-.5", ".5", "0.", "00.3", "1.e1", "5E-2", "5e-1", "-Infinity", "+Infinity",
            "0/1", "foo", "true", "false", "NULL", "\u2009  / f \u00a0", "2.1.0", "0x0000", "0x0.0", "0x10",
            "1\n2",
        ):
            yield ["--" + key + "=" + value, "root"]


def numeric_cases():
    """Compare both JS coercion and exact JSON spelling, including midpoints."""
    def dyadic(coefficient, power):
        if power >= 0:
            return str(coefficient << power)
        return f"{coefficient * 5**(-power)}e{power}"

    samples = [
        "9007199254740991", "9007199254740992", "9007199254740993",
        "9007199254740995", "-9007199254740993", "1000000000000000128",
        "1.0000000000000001", "9.9999999999999999", "0x20000000000001",
        "1.7976931348623157e308", "1.8e308", "-1e309", "7e-324", "1e-323",
        "1.4e-999", "0.0000001", "1e+21", "-2.5e-324", "-2e-324", "1e+100001",
        "0e100001", "0.000000000123456789123456789", "-0.0", "1.e1000",
        ".e2", "1e", "1e+", "1e--1", "1e0e1", "1.00.3", "1e9999999999999999999x",
        "0x"+"f"*256, "1e"+"9"*128, "-0e"+"9"*128, "1e-"+"9"*128,
        "0."+"0"*399+"17e400", "1"+"0"*400+"e-400",
    ]
    for key in ["depth", "fetch-retries", "browser", "json"]:
        for s in samples:
            yield ["config", "list", "--" + key + "=" + s]
    # Normal and subnormal powers of two have distinct lower gaps.
    for e in range(-1074, 1024):
        yield ["--depth=" + dyadic(1,e)]
    for e in (-1074, -1073, -1022, -1021, -999, -52, -1, 0, 1, 52, 53, 100, 970, 971):
        for coefficient in (1, 3, 5, (1<<53)-1, (1<<53)+1, (1<<53)+3, (1<<54)-1):
            value = dyadic(coefficient,e-1)
            for sign in ("", "-"):
                yield ["--expect-result-count=" + sign + value]
    for width in (52,53,54,62,63,64,96,128,513,1023,1024):
        for delta in (-3,-1,0,1,3):
            value = (1<<width) + delta
            for convert in (str, hex, oct, bin):
                yield ["--fetch-timeout=" + convert(value)]


def dates():
    for value in (
        "0", "1", "12", "13", "31", "32", "49", "50", "67", "99", "100", "0100", "0001",
        "2024", "2024-02", "2024-2", "2024-02-30", "2024-02-32", "2024-00-00", "0000-01-01",
        "2024.2.4", "2024/2/4", "03/14/2024", "01/02/03", "1.25", "13.0", "24.2",
        "2024-03-10T02:30:00", "2024-11-03T01:30:00", "2024-09-01T00:00:00",
        "2024-02-29T12:34Z", "2024-01-01T10:20:30+0200", "2024-01-01t15:20z",
        "2024-02-23 09:25", "2020-02-12T24:00", "2020-02-12T24:00:01Z",
        "2020-05-03T12:11:10.876543Z", "2024-02-29Z", "--", "0x10", "foo", "",
        "0000-01-01T00:00:00.000+02:00", "-000001-12-31T23:00:00Z", "+010000-01-01",
        "+010000-01-02T03:04:05.789Z", "9999-12-31T22:00:00-0500",
        "+275760-09-13T00:00:00.000Z", "+275760-09-13T00:00:00.001Z", "-000000-01-01",
        "-000000", "-000000-04-08", "-000000-12-20T00:00:00Z", "2024-03-31T01:30",
        "2024-10-27T01:30",
        "--before=2021-05-04", "--foo=1", "--no-omit=1", "--foo=2024-11-03 01:30",
        "archive=2024-03-10 02:15", "x=12", "x=13", "abc=2020", "x=2020-04-15T02:31:00Z",
    ):
        yield ["--before=" + value]


def results(npm, env, binary, inputs):
    payload = json.dumps(inputs).encode()

    def run(cmd):
        return json.loads(subprocess.check_output(
            guard([], cmd), input=payload, env=env, cwd=npm, timeout=90))

    with ThreadPoolExecutor(max_workers=2) as pool:
        expected, observed = pool.map(run, (
            ["node", "--no-global-search-paths", "-e", ORACLE], [binary, "--config"]))
    for case, want, got in zip(inputs, expected, observed, strict=True):
        if "values" in got:
            got["serialized"] = got["values"]
            got["values"] = json.loads(got["values"])
            got["events"] = json.loads(got["events"])
            got["inherited"] = json.loads(got["inherited"])
        yield case, want, got


def check_options(npm, env, binary):
    inputs = list(cases(npm, env))
    def check(environment, rows):
        for case, want, got in results(npm, environment, binary, rows):
            if not json_equal(want, got):
                raise AssertionError(f"config options {case!r}, TZ={environment.get('TZ')!r}: "
                                     f"npm={want!r}, vnpm={got!r}")

    check(env, inputs)
    numbers = list(numeric_cases())
    if len(numbers) != 2662:
        raise AssertionError(("numeric case count", len(numbers)))
    check(env, numbers)
    date_rows = list(dates())
    zones = [None, "UTC", "America/New_York", "Europe/London", "Asia/Shanghai", "Asia/Kathmandu"]
    for zone in zones:
        check(dict(env, TZ=zone) if zone else env, date_rows)
    print(f"Typed config: {len(inputs)} command and global CLI cases, "
          f"{len(numbers)} numeric cases and {len(date_rows)*len(zones)} timezone cases match.")
