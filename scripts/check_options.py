"""Compare typed command-line entries with @npmcli/config on the pinned tree.

Exercise every command option reference as well as configuration keys that
do not occur in command help. Only Config.loadDefaults and Config.loadCLI
are invoked. No files or accounts named by those flags are opened.
"""

from concurrent.futures import ThreadPoolExecutor
import json
import random
import subprocess

from check_data import json_equal
from check_url_options import batches as url_batches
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


def legacy_dates():
    # Date.parse via nopt. RFC mail and HTTP dates, asctime, Date.toString,
    # named months, DST gaps and folds, fractions, invalid clocks, TimeClip.
    for value in (
        "Thu, 01 Jan 1970 00:00:00 GMT", "Sun, 06 Nov 1994 08:49:37 GMT",
        "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994",
        "Tue, 15 Nov 1994 08:12:31 +0000", "04 Dec 1995 00:12:00 GMT", "Nov 6, 1994",
        "December 17, 1995 03:24:00", "17 December 1995 3:24 PM", "2011 Dec 04", "January",
        "Jan 1", "Jan 12", "Jan 31", "Jan 32", "Jan 99", "Jan 00", "Jan 0001", "Jan 0000 1",
        "0 Jan 23", "31 Jan 42", "99 Jan 23", "1 Jan 00", "1 Jan 0001", "Jan 2024", "Jan 2024 03",
        "Jan 3 2024 12:30am", "Jan 3 2024 12:30 am", "Jan 3 2024 0:30 pm", "Jan 3 2024 13:30 pm",
        "Jan 3 2024 8pm", "Dec 04 1995 08:07:06.123456Z",
        "Mon, 25 Dec 1995 13:30:00 GMT+0530 (India Standard Time)",
        "Wed Apr 16 2014 18:30:00 GMT-0700 (Pacific Daylight Time)", "Oct 1, 2023 02:30:00 PST",
        "March 10, 2024 2:30", "2024-01-01 03:04:05 GMT", "2024-01-01 (UTC)",
        "2024-01-01 00:00 +0530", "May 1 2024 UTC", "Jan 1 1970 Z", "Jan 1 1970 +0530",
        "Jan 1 1970 GMT+05:30", "Oct 1, 2023 UT", "Jan 1 1970 CST", "Jan 1 1970 CET",
        "Jan 1 1970 IST", "Jan 1 1970 GMT+5", "Jan 1 1970 12:00 GMT+24:15",
        "Jan 1 1970 00:00:31.999 -0500", "Feb 29 2023", "Feb 31 2023", "02 Jan 2000 24:00",
        "Jan 1 1970 1:2:3", "Sep, 04, 2023", "Sep 04th 2023", "JanFeb 1 1970", "Other 1 Jan 1970",
        "Hello Jan 1, 1970", "1970-Jan-01", "foo=1 Jan 1970 GMT", "--before=Oct 10 2021",
        "July 04 2019 15:00:00 -07:00 (PDT)", "8:30:00 Jan 01 1970",
        "Jan 1, 1970 0:00:00 UTC (foo (nested) time)", "Thu, 01 Jan 1970 00:00:00 GMT (comment",
        "Jan 32 1970", "Mar 15 10000", "31 Feb -000001", "Tue Jul 18 2023 18:00:00 GMT+0200",
        "July 18 2023 18:00:00GMT+0200", "1 Jan 1970 12:00GMT", "1 Jan 1970 12:00PST",
        "Jan 1 1970 12:00-08", "Jan 1 1970 12:00:00 EST+0100", "1 Jan 1970 GMT+2365",
        "1 Jan 1970 GMT+05:65", "1 Jan 1970 GMT+005", "1 Jan 1970 GMT+5:05", "1 Jan 1970 GMT+99",
        "1 Jan 1970 GMT+100:45", "1 Jan 1970 GMT+2400", "1 Jan 1970 12:34.5", "1 Jan 1970 12:",
        "1 Jan 1970 12::", "1 Jan 1970 12::34.100", "1 Jan 1970 12:34:60", "1 Jan 1970 12:34:56.",
        "1 Jan 1970 24:00:00.0001", "1 Jan 1970 23:60:00", "1 Jan 1970 00:00:00z",
        "1 Jan 1970 GMT UTC", "1 Jan 1970 PDT EST", "1 Jan 1970 PDT GMT", "1 Jan 1970 UTC+5",
        "1 Jan 1970 +00:00", "1 Jan 1970 -0200", "Dec-17-1995", "May-12-2023", "Jan-01-1970",
        "12-Jan-1970", "12 Jan-1970", "1 Jan,1970", "May5 2020", "5May2020", "5May 2020",
        "12Jan1970", "Jan.1.1970", "Jan 01 1970 2", "Jan Feb 1 1970", "Jan 1 Feb 1970",
        "Nov 15 1994 Tue", "Nov 1 2024 pm", "Mar 2024 Fri 1", "Aug 00 2024", "Mar 01 40",
        "Jan 01 0234", "Dec 4 95 08:40 pm (GMT)", "Jan 01 1970 (UTC) GMT",
        "1970 Jan 01 00:00 (foo) GMT", "1970 Jan 01 12:00 UCT", "1970 Jan 01 12:00 ET",
        "1970 Jan 01 12:00 HST", "1970 Jan 01 12:00 AKST", "1970 Jan 01 12:00 EDT",
        "1970 Jan 01 12:00 CDT", "1970 Jan 01 12:00 MST", "1970 Jan 01 12:00 MDT",
        "1970 Jan 01 12:00 PDT", "1970 Jan 01 12:00 EST", "UTC Jan 01 1970",
        "1970-01-01 00:00:00+02:00", "1970-01-01GMT", "1970-01-01 GMT+05:30", "1970-01-01 UTC",
        "1970-01-01 PST", "Thu, 1970-01-01 00:00:00 GMT", "2024-1-1T12:34:56Z",
        "1/1/2024T12:34:56Z", "Jan 1 1970 T00:00:00Z", "Jan 1 1970, 12:30 pm PST",
        "01 Jan 1970 24:00 +0530", "1 Jan 1970 08:20:30 +123:11", "1970-01-01 12:23:12 UTC+3",
        "1970-01-01 8:3:2", "Thu 1 1 1970", "2024 1 1", "1.2.2024 3:4 UTC", "April(UTC)1,2023",
        "Nov 6 1994 GMT+01:00 (a (b) c)", "Apr 6 2023 PDT (PST) 8:00:00", "2024T12:34:56Z",
        "2024-01T12:34Z", "2024-1T12:34Z", "Jan 1 1970 13:60", "Jan 1 1970 13:61",
        "Jan 1 1970 13:59:61", "Jan 1 1970 13:61:61", "1 Jan 1970 12:30:00.5PM",
        "1 Jan 1970 12:00PM", "1 Jan 1970 18:00(GMT)", "1 Jan 1970 12:00am GMT",
        "1 Jan 1970 12:34:99Z", "1 Jan 1970 12:60:00Z", "1 Jan 1970 12:00:00.123 GMT",
        "1 Jan 1970 12:00:00.1GMT", "1 Jan 1970 12:00:00 GMT +5:00", "1 Jan 1970 12:00:00 +0060",
        "1 Jan 1970 12:00:00 +07:70", "1 Jan 1970 12:00:00 +070", "1 Jan 1970 12:00:00 +12345",
        "1 Jan 1970 -1", "Jan 0", "Jan 1 2 3", "Jan 1 2 3 4", "Jan 1 2 3 4 5", "0000-01-01 Z",
        "2009 01", "4 Dec 0000 UTC", "0001 Dec 04", "Mar 15 100000", "Sep 13 275760 UTC",
        "Jan 1 2024 12:30:00-100", "12:30:00 1970-01-01", "Dec 15, 2005, 12:00",
        "12:34, Jan 1, 1970", "Jan 1 1970 12:34:56, GMT", "JAN (abc) 1 1970 , 6 PM",
        "1 Jan 1970 (foo)", "12:34AM JAN 01 1970", "06 Jan 2014T00:00:00Z",
        "Jan-07-92 23:00:00 EST", "1/1/1970 -0500", "2024-11-03 01:30:00 -0400", "1970-01-01 BST",
        "2001-1-2 14:30:00 GMT-0400 (EST)", "23:01 +0000 Jan 1 1970",
        "04 DECEMBER 1995 00:12:00 GMT+0000", "Mon, 04 Dec 1995 00:12:00 -0000", "11:00 UTC",
        "1970-02-02 00:00:60", "1970-01-01T00:00:60Z", "1970-01-01T00:00:00.00-2500",
        "1970-01-01T00:00:00.0-2360", "2021-02-29T24:00:00.0001Z", "1 Jan 12:60 49 PST",
        "1 Jan 12:60 49 50 PST", "1 Jan 12:99 1 PST", "1 Jan 12:99 1 1 PST",
        "1 Jan 12:59:99 3 PST", "1 Jan 12:99 1970 PST", "1 Jan 12:99 12 1970 PST",
        "1 Jan 12: 20 PST", "1 Jan 12:: 40 PST", "1 Jan 12:00 01 PST", "Jan 31 12:30:00 01 GMT",
        "Jan 1 12:30:60 42 GMT", "Jan 1 12:60 GMT+5", "1 Jan 1970 12:00 +05:80",
        "1 Jan 1970 12:00 +05:", "13 Sep 275760 00:01 +0000", "13 Sep 275760 04:00 +0300",
        "13 Sep 275760", "14 Sep 275760 GMT+24", "Sep 13 275760 00:01:00 GMT",
        "1 Jan 1970 00:00:00.999 UTC +00:01", "00:00:00 1970-01-01 GMT",
        "1970-01-01 23:59:59.9999+05:45", "1969-12-31T23:59:59.9999Z",
        "1 Jan 1970 00:00:00.00199 GMT", "12 Sep 275760", "13 Sep 275760 00:00 +0000",
        "13 Sep 275760 03:00 +0300", "14 Sep 275760", "14 Sep 275760 GMT", "April 3 12:60 1 PST",
        "3 January 2020 01:59:59 +0000", "2024-03-10 02:30 EDT", "03 Nov 2024 01:30:00 EST",
        "Mar 31 2024 1:30", "October 27 2024 01:30", "1970-01-01 (UTC)",
        "1970-01-01 00:00 GMT+05:45 (Nepal Time)",
    ):
        yield value


def generated_dates():
    """Date is parsed (workspaces/config/test/parse-field.js), extended to legacy JS syntax."""
    rng = random.Random(20261223)
    months = "January February March April May June July August September October November December".split()
    for value in ("13 Sep 275760 00:00 +0000", "13 Sep 275760 00:01 +0000", "13 Sep 275760 03:00 +0300",
                  "13 Sep 275760 04:00 +0300", "13 Sep 275760", "14 Sep 275760", "12 Sep 275760",
                  "14 Sep 275760 GMT+24", "14 Sep 275760 GMT", "Sep 13 275760 00:01:00 GMT"):
        yield ["--before=" + value]
    for _ in range(2400):
        mon = rng.choice(months)
        mon = rng.choice([mon, mon.upper(), mon.lower()[:3], mon[:3]+'.'])
        day = rng.choice([0, 1, 3, 7, 15, 28, 29, 31, 32])
        year = rng.choice([0, 1, 12, 32, 49, 50, 99, 1949, 1970, 2000, 2020, 2024, 2038, 2999, 9999, 10000])
        time = rng.choice(['12:00:00', '4:3', '22:30:00', '24:00', '00:00:00.1234567', '12:59 AM',
                           '12:59 PM', '12:60', '01:59:59.001', '13:59 PM', '13:61:00', '24:01'])
        dow = rng.choice(['', 'Tue, ', 'Wednesday ', '(comment) '])
        zone = rng.choice(['', ' GMt', ' utc', ' +0800', ' Z', ' -05:00', ' GMT+0000 (UTC)', ' PST',
                           ' cst', ' GMT+530', ' XYZ', ' +02', ' GMT-05:30 (local)', ' -0030'])
        date = rng.choice([f'{day} {mon} {year}', f'{mon} {day}, {year}', f'{year}-{mon}-{day}',
                           f'{day:02d}-{mon}-{year:02d}', f'{day}{mon}{year}', f'{mon}  {day} {time} {year}'])
        yield ["--before=" + dow + date + ('' if time in date else ' '+time) + zone]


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
    for value in legacy_dates():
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


def negated_cases(npm, env):
    # nopt-lib.js parse(): no- selects the Boolean branch, then the
    # alternative types of a union decide whether lookahead is consumed.
    source = """
      const { definitions } = require('@npmcli/config/lib/definitions')
      const rows = Object.entries(definitions).map(([key, def]) =>
        [key, [def.type].flat().filter(v => typeof v === 'string')])
      console.log(JSON.stringify(rows))
    """
    definitions = json.loads(subprocess.check_output(
        guard([], ["node", "--no-global-search-paths", "-e", source]), env=env, cwd=npm, timeout=40))
    ordinary = ["true", "false", "null", "-", "--", "-v", "--version", "--tag=x", "alpha",
                "0", "3", "-2", "0.5", "  ", ""]
    for name, choices in definitions:
        for word in dict.fromkeys(ordinary + choices):
            for prefix in ("--no-", "--no-no-"):
                flag = prefix + name
                yield ["config", "get", name, flag, word, "--json", "--", "file"]
                yield ["config", "get", name, flag + "=" + word, "--json", "--", "file"]


def negated_commands():
    # Applying the resulting options is visible beyond the token stream.
    from check_cli import Case
    for key, value in (("diff", "--diff"), ("diff", "--"), ("script-shell", "--no-save"),
                       ("name", "-x"), ("depth", "-3.5"), ("depth", "0x10"),
                       ("lockfile-version", "3"), ("omit", "dev"), ("omit", "invalid"),
                       ("include", "peer"), ("allow-directory", "root"),
                       ("replace-registry-host", "npmjs"), ("access", "restricted"),
                       ("browser", "--browser"), ("noproxy", "example.test")):
        for prefix in ("--no-", "--no-no-"):
            yield Case(["config", "get", key, prefix + key, value])
            yield Case(["config", "get", key, prefix + key + "=" + value])

    project = {"project/package.json": '{"name":"app","version":"1.0.0",'
               '"dependencies":{"x":"file:x"},"devDependencies":{"y":"file:y"}}',
               "project/x/package.json": '{"name":"x","version":"1.0.0"}',
               "project/y/package.json": '{"name":"y","version":"1.0.0"}'}
    for args in (["--no-omit", "dev"], ["--no-no-omit=dev", "--no-include", "dev"],
                 ["--no-install-strategy", "nested"], ["--no-lockfile-version=2"],
                 ["--no-allow-directory", "root"], ["--no-allow-directory=none"]):
        yield Case(["install", "--no-audit", "--offline", "--no-fund", "--ignore-scripts",
                    "--json", *args], files=project)


def check_options(npm, env, binary):
    inputs = list(cases(npm, env))
    def check(environment, rows):
        for case, want, got in results(npm, environment, binary, rows):
            if not json_equal(want, got):
                raise AssertionError(f"config options {case!r}, TZ={environment.get('TZ')!r}: "
                                     f"npm={want!r}, vnpm={got!r}")

    check(env, inputs)
    negated = list(negated_cases(npm, env))
    for start in range(0, len(negated), 600):
        check(env, negated[start:start + 600])
    urls = 0
    for rows in url_batches():
        check(env, rows)
        urls += len(rows)
    numbers = list(numeric_cases())
    if len(numbers) != 2662:
        raise AssertionError(("numeric case count", len(numbers)))
    check(env, numbers)
    date_rows = list(dates())
    if len(date_rows) != 307:
        raise AssertionError(("date case count", len(date_rows)))
    generated = list(generated_dates())
    if len(generated) != 2410:
        raise AssertionError(("generated date count", len(generated)))
    zones = [None, "UTC", "America/New_York", "Europe/London", "Asia/Shanghai", "Asia/Kathmandu"]
    for zone in zones:
        check(dict(env, TZ=zone) if zone else env, date_rows)
        check(dict(env, TZ=zone) if zone else env, generated)
    print(f"Typed config: {len(inputs)} command and global CLI cases, "
          f"{len(negated)} negated cases, {urls} URL cases, {len(numbers)} numeric cases and {len(date_rows)*len(zones)} timezone cases, "
          f"{len(generated)*len(zones)} generated dates match.")
