"""Drive npm's own Config.loadCLI, including nopt and option diagnostics."""

import json
import subprocess

from check_data import json_equal

ORACLE = r"""
const Config = require('@npmcli/config')
const options = require('@npmcli/config/lib/definitions')
const { definitions, shorthands } = options
const schema = {}
const inputs = [
  [], ['-ws', '-iwr'], ['--bef', '2020-01-01'], ['--something', 'extra'],
  ['install', '-v', 'false'], ['-gpl', 'ls', '-w', 'a', '--workspace=b'],
  ['root', '--', '-v', '--', 'x=y'], ['--json', '---', '--global'],
  ['-v', '--no-version'], ['--no-no-version'], ['--no-version=false'],
  ['--color=always', 'ls'], ['--no-color', 'prefix'], ['--unknown=1', 'hello'],
  ['--json', 'false', 'prefix'], ['--version=yes'], ['--browser', 'true', 'foo'],
  ['--message=a=b', 'version'], ['-C=dir', '--local', 'root'], ['--', '-help'],
  ['--ver'], ['-vv'], ['-v', '--foo'], ['-v', '-ws'], ['--', 'a=b', '--no-json'],
  ['--no-global', '--no-workspaces', 'prefix'], ['--unknown', 'x', '--other', 'x'],
]
for (const [name, def] of Object.entries(definitions)) {
  const t = [def.type].flat()
  schema[name] = [t.includes(Boolean), t.includes(null), t.includes(Array), def.type === String]
  for (const suffix of [['--version'], ['foo', '-v'], ['false', 'cmd'], ['--', 'tail']]) {
    inputs.push(['--' + name, ...suffix])
  }
}
for (const key of Object.keys(shorthands)) {
  inputs.push(['-' + key, 'command', '--', '--flag'], ['--' + key, 'true', 'command'])
}
function parse (args) {
  const config = new Config({...options, npmPath: process.cwd(), warn: false,
    argv: ['node', 'npm', ...args]})
  try {
    config.loadDefaults()
    config.loadCLI()
    const {remain} = config.parsedArgv
    const flags = config.data.get('cli').data
    const warnings = config.getUnknownPositionals().map(
      arg => '"' + arg + '" is being parsed as a normal command line argument.')
    return { remain, cooked: config.parsedArgv.cooked, version: !!flags.version,
      command: flags.versions ? ['version'] : remain, warnings }
  } catch (e) {
    if (e.code !== 'EUNKNOWNCONFIG') throw e
    return {error: e.message}
  }
}
console.log(JSON.stringify({schema, short: shorthands, inputs, results: inputs.map(parse)}))
"""


def check_argv(npm, env, binary):
    upstream = json.loads(subprocess.check_output(
        ["node", "--no-global-search-paths", "-e", ORACLE], cwd=npm, env=env, timeout=45
    ))
    inputs = upstream["inputs"]
    actual = json.loads(subprocess.check_output(
        [binary], input=json.dumps(inputs).encode(), cwd=npm.parent / "project", env=env,
        timeout=45
    ))
    failures = []
    for field in ("schema", "short"):
        ref, observed = upstream[field], actual[field]
        if len(ref) != len(observed):
            failures.append(f"{field}: npm={len(ref)}, vnpm={len(observed)}")
        for key in ref.keys() | observed.keys():
            if key not in ref or key not in observed or not json_equal(ref[key], observed[key]):
                failures.append(f"{field}.{key}: npm={ref.get(key)}, vnpm={observed.get(key)}")
    for args, want, got in zip(inputs, upstream["results"], actual["results"], strict=True):
        if not json_equal(want, got):
            failures.append(f"argv {args}: npm={want!r}, vnpm={got!r}")
    if failures:
        raise SystemExit("\n".join(failures))
    print(f"Config.loadCLI: {len(inputs)} argv cases, {len(actual['schema'])} keys, "
          f"{len(actual['short'])} shorthands match.")
