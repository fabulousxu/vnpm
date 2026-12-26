"""test/lib/docs.js, flat options. Compare the live config adapter to TAP."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_manual import snapshots
from reference import BIN, ROOT, check_temp_root, isolated_env
from test_ports import guard


SNAPSHOT = "flat options > full flat options object 1"

# Reproduce docs.js' process and ci-info inputs before loading the catalogue.
# Config.load and Config.flat are the public vnpm library paths, backed by the
# Lean API. The TAP fixture itself and its expected output never enter Node.
PROBE = r"""
'use strict'
const assert = require('node:assert/strict')
const { join } = require('node:path')
const [local, root, command, installed] = process.argv.slice(1)
for (const [key, value] of Object.entries({version:'2.2.2', platform:'{PLATFORM}', arch:'{ARCH}'})) {
  Object.defineProperty(process, key, { value })
}
for (const stream of [process.stdout, process.stderr]) {
  Object.defineProperty(stream, 'isTTY', {value:false})
}
Object.assign(require(join(local, 'config-ci.cjs')), {isCI:true, name:'{CI}'})
const Config = require(join(local, 'config'))
const definitions = require(join(local, 'config/lib/definitions'))

// This subset of TAP's sorted notation retains own undefined properties and
// distinguishes null-prototype maps. JSON.stringify(flat) loses both.
const format = (value, pad = '') => {
  if (value === undefined) return 'undefined'
  if (value === null || ['string', 'boolean', 'number'].includes(typeof value)) {
    if (typeof value === 'number') assert(Number.isFinite(value))
    return JSON.stringify(value)
  }
  const list = Array.isArray(value)
  const proto = Object.getPrototypeOf(value)
  assert(list || proto === null || proto === Object.prototype)
  const first = list ? 'Array [' : proto === null ? 'Null Object {' : 'Object {'
  const last = list ? ']' : '}'
  const keys = Object.keys(value)
  if (!keys.length) return first + last
  if (!list) keys.sort((a, b) => a.localeCompare(b, 'en'))
  const rows = keys.map(k => pad + '  ' + (list ? '' : JSON.stringify(k) + ': ') +
    format(value[k], pad + '  ') + ',')
  return [first, ...rows, pad + last].join('\n')
}

async function run () {
  const config = new Config({
    ...definitions, npmPath:join(root, 'other'), excludeNpmCwd:true,
    // test/fixtures/mock-npm.js defaultConfigs
    argv:[process.execPath, 'npm', command, '--fetch-retries=0', '--cache=' + join(root, 'cache'),
      '--loglevel=silly', '--color=false'],
    env:{HOME:process.env.HOME, PREFIX:join(root, 'global'), EDITOR:process.env.EDITOR, SHELL:process.env.SHELL},
  })
  await config.load()
  assert.equal(config.valid, true)
  assert.deepEqual(config.parsedArgv.remain, [command])
  const flat = config.flat
  assert.equal(flat, config.flat)
  // lib/npm.js' getter adds the host and CLI metadata after config.flatten.
  // Keep the two independent package versions distinct and forbid overwrites.
  const host = {nodeVersion:process.version, npmVersion:installed, npmCommand:command}
  assert.notEqual(config.get('npm-version'), installed)
  for (const key of Object.keys(host)) assert(!Object.hasOwn(flat, key))
  Object.assign(flat, host)
  process.stdout.write(format(flat))
}
run().catch(error => { console.error(error); process.exitCode = 1 })
"""


def run(args, cwd, env):
    result = subprocess.run(guard([], args), cwd=cwd, env=env, capture_output=True, timeout=45)
    if result.returncode or result.stderr:
        raise AssertionError(("flat options process", result.returncode, result.stderr))
    return result.stdout


def command_info(binary, root, env):
    # Exercise the installed launcher/version path. The command timer records
    # the resolved command actually run, independently of the requested argv.
    app = root / "app"
    (app / "bin").mkdir(parents=True)
    for name in ("npm-cli.js", "launcher.cjs"):
        shutil.copy2(ROOT / "bin" / name, app / "bin" / name)
    shutil.copy2(binary, app / "bin/vnpm")
    (app / "package.json").write_text('{"name":"npm","version":"3.3.3"}')
    report = json.loads(run([app / "bin/vnpm", "version", "--json", "--timing",
                             "--loglevel=silent", "--logs-max=1"], root / "prefix", env))
    timing, = (root / "cache/_logs").glob("*-timing.json")
    data = json.loads(timing.read_bytes())
    command, = [k.removeprefix("command:") for k in data["timers"] if k.startswith("command:")]
    if report["npm"] != data["metadata"]["version"] or data["metadata"]["command"][0] != command:
        raise AssertionError("flat options CLI metadata mismatch")
    return command, report["npm"]


def clean(raw, root, node):
    # cleanCwd maps npm's installation and its TAP directory to {CWD}.
    # Restrict that substitution to the actual root for each path. In vnpm
    # node-gyp belongs to the verified child runtime, outside the mock tree.
    text = raw.decode()
    for key in ("cache", "globalconfig", "globalIgnoreFile", "npmBin", "npxCache", "tufCache", "nodeGyp"):
        base = BIN.parent / "lib/vnpm-child" if key == "nodeGyp" else root
        label = f'  "{key}": '
        prefix = label + json.dumps(str(base) + "/", ensure_ascii=False)[:-1]
        if text.count(prefix) != 1:
            raise AssertionError(("unexpected flat options root", key))
        text = text.replace(prefix, label + '"{CWD}/')
    executable = '  "nodeBin": ' + json.dumps(str(node), ensure_ascii=False) + ','
    if text.count(executable) != 1:
        raise AssertionError("unexpected flat options Node executable")
    return text.replace(executable, '  "nodeBin": "{NODE}",').encode()


def check_flat_doc(binary):
    expected = snapshots()[SNAPSHOT].encode()
    with tempfile.TemporaryDirectory(prefix="vnpm-flat-doc-", dir=check_temp_root()) as directory:
        root = Path(directory)
        env = isolated_env(root) | {"EDITOR": "{EDITOR}", "SHELL": "{SHELL}", "LC_ALL": "C"}
        (root / "other").mkdir()
        (root / "other/package.json").write_text('{"version":"1.1.1"}')
        command, installed = command_info(binary, root, env)
        node = Path(shutil.which("node", path=env["PATH"])).resolve(strict=True)
        raw = run([node, "--no-global-search-paths", "-e", PROBE, ROOT / "workspaces",
                   root, command, installed], root / "prefix", env)
        actual = clean(raw, root, node)
        if actual != expected:
            index = next((n for n, (a, b) in enumerate(zip(actual, expected)) if a != b),
                         min(len(expected), len(actual)))
            raise AssertionError((SNAPSHOT, "first differing byte", index, len(actual), len(expected)))
    print("Docs: full flat options TAP snapshot matches the config API and CLI metadata.")


if __name__ == "__main__":
    check_flat_doc(BIN / "vnpm")
