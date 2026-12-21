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
  const listener = (level, title, ...args) => {
    if (level === 'warn' && title === 'invalid config') invalid.push([title,...args].join(' '))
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
    return {remain:c.parsedArgv.remain, warnings, invalid, inherited, keys:Object.keys(data), values:data}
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
            got["values"] = json.loads(got["values"])
            got["inherited"] = json.loads(got["inherited"])
        yield case, want, got


def check_options(npm, env, binary):
    inputs = list(cases(npm, env))
    for case, want, got in results(npm, env, binary, inputs):
        if not json_equal(want, got):
            raise AssertionError(f"config options {case!r}: npm={want!r}, vnpm={got!r}")
    print(f"Typed config: {len(inputs)} command and global CLI option cases match.")
