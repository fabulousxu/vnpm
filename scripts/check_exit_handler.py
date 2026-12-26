"""Offline comparison of npm startup and exit callbacks with vnpm.

Node versions are injected only in these child processes. Neither implementation
consults a registry, and busy streams and late results have explicit handshakes.
"""

from pathlib import Path
import json
import os
import re
import shlex
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from reference import BIN, REVISION, SOURCE
from test_ports import guard


ENGINE = r"""
Object.defineProperty(process, 'version', { value: process.argv[1] })
process.argv = [process.execPath, ...process.argv.slice(2)]
require(process.argv[1])
"""


def engines(npm, binary, setup):
    """entry.js 7, 9–13 with the real command and adjacent range boundaries."""
    cases = [
        ("12.6.0", [], False),
        ("v27.0.0-alpha.0.0.0", ["--version"], True),
        ("v28.0.0-alpha.0.0.0", ["--version"], True),
        ("v27.0.0-rc.0", ["--version"], True),
        ("v26.0.0-alpha.0", ["--version"], False),
        ("v23.0.0-alpha.0", ["--version"], False),
        ("v22.22.1", ["root", "--loglevel=info"], False),
        ("v22.22.2", ["root", "--loglevel=info"], True),
        ("v24.14.9", ["root"], False),
        ("v24.15.0", ["root"], True),
        ("v26.0.0", ["--version"], True),
        ("v20.1.0", ["--version", "--loglevel=error"], False),
    ]
    real = shutil.which("node")
    if not real:
        raise RuntimeError("Node required for pinned CLI comparison")
    for version, args, supported in cases:
        wrapper = (
            "#!/bin/sh\n"
            "if [ \"$#\" = 1 ] && [ \"$1\" = --version ]; then\n"
            "  printf '%s\\n' " + shlex.quote(version) + "\n  exit 0\nfi\n"
            "exec " + shlex.quote(real) + " \"$@\"\n"
        )
        case = Case(args, files={"bin/node": wrapper}, executable=("bin/node",),
                    env={"PATH": "{BASE}/bin:" + os.environ["PATH"]})
        results = []
        with tempfile.TemporaryDirectory(prefix="engine-", dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            oracle = [real, "--no-global-search-paths", "-e", ENGINE, version,
                      npm / "bin/npm-cli.js"]
            for command in (oracle, [binary]):
                root.mkdir()
                cwd, child = fixture(case, root, setup)
                run = subprocess.run(guard([], [*command, *args]), cwd=cwd, env=child,
                                     capture_output=True, timeout=30)
                results.append((run.returncode, run.stdout, run.stderr, snapshot(root)))
                shutil.rmtree(root)
        expected, actual = results
        warns = not supported and "--loglevel=error" not in args
        if (expected[0] != (0 if args else 1)
                or (b"does not support Node.js " + version.encode() + b"." in expected[2]) != warns):
            raise AssertionError((version, args, "unexpected npm behavior", expected[:3]))
        if expected != actual:
            raise AssertionError((version, args, expected[:3], actual[:3],
                                  sorted(set(expected[3]) ^ set(actual[3]))))
    return len(cases)


ORACLE = r"""
const fs = require('node:fs')
const path = require('node:path')
const { EventEmitter } = require('node:events')
const { Writable } = require('node:stream')
const Module = require('node:module')
const assert = require('node:assert/strict')
const { log, output, input, META } = require('proc-log')
const Display = require('./lib/utils/display.js')
const ExitHandler = require('./lib/cli/exit-handler.js')
const { getError } = require('./lib/utils/error-message.js')
const { outputError, jsonError } = require('./lib/utils/output-error.js')
const rows = JSON.parse(fs.readFileSync(0, 'utf8')).map(row => JSON.parse(row))

const enter = async item => {
  const target = require.resolve('./lib/cli/entry.js')
  const load = Module._load
  let npm
  let executed = false
  let called = 0
  Module._load = function (request, parent) {
    if (parent?.filename === target) {
      if (request === './update-notifier.js') return async instance => {
        assert.equal(instance, npm)
        assert.equal(executed, true)
        called++
        return item.message
      }
      if (request === '../npm.js') return class {
        updateNotification = null
        version = require('./package.json').version
        argv = []
        async load () { return { exec: true, command: 'root', args: [] } }
        async exec () { executed = true }
      }
      if (request === './exit-handler.js') return class {
        setNpm (instance) { npm = instance }
        registerUncaughtHandlers () {}
        exit (err) { if (err) throw err }
      }
    }
    return Reflect.apply(load, this, arguments)
  }
  try {
    const proc = Object.assign(new EventEmitter(), {
      argv: ['node', 'npm', 'root'], version: process.version,
    })
    await require('./lib/cli/validate-engines.js')(proc, () => require(target))
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(called, 1)
    return npm.updateNotification
  } finally {
    Module._load = load
  }
}

const display = async (item, stdout, stderr) => {
  const display = new Display({ stdout, stderr })
  await display.load({
    heading: 'npm', loglevel: item.level || 'notice', json: !!item.json, progress: false,
    stderrColor: false, stdoutColor: false, timing: false, unicode: false,
  })
  return display
}

const fail = async item => {
  let stdout = ''
  let stderr = ''
  const active = await display(item, { write: s => { stdout += s } }, { write: s => { stderr += s } })
  try {
    const npm = { loaded: true, config: { get: key => item[key] } }
    const error = Object.assign(new Error(item.error.message), item.error)
    const command = { constructor: { isShellout: !!item.shellout } }
    const result = getError(error, { npm, command, pkg: {} })
    for (const line of item.buffer || []) output.buffer(line)
    outputError(result)
    output.flush({ [META]: true, json: !!item.json, jsonError: jsonError(result, npm) })
    return { code: result.exitCode, stdout, stderr }
  } finally {
    active.off()
  }
}

const notice = async item => {
  const events = []
  const dir = fs.mkdtempSync(path.join(process.env.TMPDIR, 'notice-'))
  const marker = path.join(dir, '_update-notifier-last-checked')
  const npm = {
    loaded: true, flatOptions: { cache: path.join(dir, '_cacache') },
    updateNotification: item.mode === 'late' ? null : item.message,
  }
  if (item.mode === 'record-error') fs.mkdirSync(marker)
  const failure = Object.assign(new Error('broken pipe'), { code: 'EPIPE' })
  const pending = []
  let waiting
  const firstWrite = new Promise(resolve => { waiting = resolve })
  const stderr = new Writable({
    write (chunk, encoding, done) {
      const write = () => {
        const value = chunk.toString()
        if (value) {
          assert.equal(value, 'npm notice ' + item.message + '\n')
          events.push('notice ' + item.message)
        }
        done(item.mode === 'pipe' ? failure : undefined)
      }
      if (item.mode === 'blocked') {
        pending.push(write)
        waiting()
      } else write()
    },
  })
  const failed = new Promise(resolve => stderr.once('error', resolve))
  const stdout = { write (text, done) {
    assert.equal(text, '')
    if (item.mode !== 'record-error') assert.equal(fs.existsSync(marker), false)
    events.push('stdout')
    done()
  } }
  const active = await display(item, stdout, stderr)
  const observe = (level, key, message) => {
    if (level === 'resume') events.push('resume')
    if (level === 'verbose' && key === 'update-notifier') events.push(key + ' ' + message)
  }
  process.on('log', observe)
  try {
    const proc = Object.assign(new EventEmitter(), {
      stdout,
      stderr: { write (chunk, done) {
        assert.equal(chunk, '')
        if (item.mode === 'late') npm.updateNotification = item.message
        stderr.write(chunk, err => {
          events.push('stderr')
          done(err)
        })
      } },
      exitCode: item.inherited ?? undefined,
    })
    const exited = new Promise(resolve => { proc.exit = code => resolve(code ?? 0) })
    const handler = new ExitHandler({ process: proc })
    handler.setNpm(npm)
    handler.registerUncaughtHandlers()
    if (item.mode === 'uncaught') {
      input.start()
      proc.emit('uncaughtException', Object.assign(new Error('editor could not start'), { code: 'ENOENT' }))
    } else handler.exit()
    if (item.mode === 'blocked') {
      await firstWrite
      assert.equal(fs.existsSync(marker), false)
      const nextWrite = new Promise(resolve => { waiting = resolve })
      pending.shift()()
      await nextWrite
      assert.equal(events.at(-1), 'notice ' + item.message)
      assert.equal(fs.existsSync(marker), false)
      pending.shift()()
    }
    const code = await exited
    if (item.mode === 'pipe') assert.equal(await failed, failure)
    const value = !fs.existsSync(marker) ? 'absent' :
      fs.statSync(marker).isDirectory() ? 'directory' : fs.readFileSync(marker, 'utf8')
    return { code, events, marker: value }
  } finally {
    active.off()
    process.off('log', observe)
    stderr.destroy()
    fs.rmSync(dir, { recursive: true })
  }
}

;(async () => {
  const results = []
  for (const row of rows) {
    const run = { entry: enter, error: fail, notice }[row.kind]
    results.push(await run(row))
  }
  process.stdout.write(JSON.stringify(results) + '\n')
})().catch(err => { console.error(err); process.exitCode = 1 })
"""


def handler_cases():
    """entry.js 16, 17 and exit-handler.js 10, 11, 13, 16–22, 32–35."""
    notice = "you should update npm!"
    for message in (notice, None):
        yield {"kind": "entry", "message": message}
    bad = {"message": "Error: EBADTHING Something happened"}
    yield {"kind": "error", "error": bad, "json": True}
    yield {"kind": "error", "error": bad, "json": True,
           "buffer": [{"output_data": 1}, {"more_data": 2}]}
    yield {"kind": "error", "error": bad, "buffer": ["output_data", "more_data"]}
    for mode, level, inherited in [
        ("normal", "error", None), ("uncaught", "error", None), ("blocked", "error", None),
        ("pipe", "error", 7), ("late", "notice", None), ("silent", "silent", None),
        ("record-error", "verbose", None),
    ]:
        yield {"kind": "notice", "mode": mode, "level": level,
               "inherited": inherited, "message": notice}
    numeric = "Error with code type number"
    yield {"kind": "error", "error": {"message": "Error with errno", "errno": 127}}
    yield {"kind": "error", "error": {"message": numeric, "code": 404}}
    keys = ("code", "syscall", "file", "path", "dest", "errno")
    yield {"kind": "error", "error": {"message": numeric, **{k: k + "-hey" for k in keys}}}
    fields = {k: k + "-https://user:pass@registry.npmjs.org/" for k in ("type", "stack", "pkgid")}
    yield {"kind": "error", "error": {"message": numeric, **fields}, "level": "verbose"}


def handlers(npm, setup):
    rows = list(handler_cases())
    data = json.dumps([json.dumps(row) for row in rows]).encode()
    runs = []
    with tempfile.TemporaryDirectory(prefix="exit-", dir=npm.parent) as temp:
        root = Path(temp) / "fixture"
        for command in (["node", "--no-global-search-paths", "-e", ORACLE],
                        [BIN / "dataProbe", "exitHandler"]):
            root.mkdir()
            child = setup(root)
            initial = snapshot(root)
            run = subprocess.run(guard([], command), cwd=npm, input=data, env=child,
                                 capture_output=True, timeout=30)
            if run.returncode or run.stderr or initial != snapshot(root):
                raise AssertionError((command[0], run.returncode, run.stderr, run.stdout))
            out = json.loads(run.stdout)
            if len(out) != len(rows):
                raise AssertionError((command[0], "incomplete exit comparison", run.stdout))
            runs.append(out)
            shutil.rmtree(root)
    for row, expected, actual in zip(rows, *runs, strict=True):
        if expected != actual:
            raise AssertionError((row, expected, actual))
    return len(rows)


def trace_snapshots():
    path = "tap-snapshots/test/lib/cli/exit-handler.js.test.cjs"
    data = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}, timeout=15)
    rows = re.findall(rb"^exports\[\x60test/lib/cli/exit-handler\.js TAP handles unknown error "
                      rb"with logs and debug file > (logs|debug file contents) 1\x60\] = "
                      rb"\x60\n([^\x60]+)\n\x60$", data, re.M)
    if len(rows) != 2 or set(dict(rows)) != {b"logs", b"debug file contents"}:
        raise AssertionError(("exit snapshots", path, rows))
    return dict(rows)


def check_debug(root, stamp, version, node, timers, debug, stderr):
    # The original cleanSnapshot removes timing config:load:* because it is
    # host-dependent. Require the one Lean event in its exact place and
    # reconcile every duration against the independently written timing file.
    host = os.uname()
    replacements = [(b"{CWD}", os.fsencode(root)), (b"{DATE}", stamp.encode()),
                    (b"{OS}", os.fsencode(host.sysname + " " + host.release)),
                    (b"{NODE-VERSION}", b"node " + node), (b"{NPM-VERSION}", b"v" + version.encode())]
    for key, template in trace_snapshots().items():
        disk = key == b"debug file contents"
        prefix = b"XX " if disk else b""
        lines = template.split(b"\n")
        if lines[4] != prefix + b"timing npm:load:configload Completed in {TIME}ms":
            raise AssertionError((key, lines))
        lines.insert(5, prefix + b"timing config:load:flatten Completed in {TIME}ms")
        expanded = []
        for index, line in enumerate(lines):
            if not line.startswith(prefix):
                raise AssertionError((key, index, line))
            line = line.removeprefix(prefix)
            if b"{TIME}" in line:
                timer = line.split(b" ")[1].decode()
                line = line.replace(b"{TIME}", str(timers[timer]).encode())
            for name, value in replacements:
                line = line.replace(name, value)
            expanded.append((str(index).encode() if disk else b"npm") + b" " + line + b"\n")
        expected = b"".join(expanded)
        actual = debug if disk else stderr
        if actual != expected:
            raise AssertionError((key, expected, actual))


def check_pending(timers, pending, debug):
    # Check both positions of the unfinished pair using the actual start
    # timestamps recorded in the debug file, including the signed endpoint.
    stamps = re.findall(rb"^\d+ silly unfinished npm timer (\w+) (\d+)$", debug, re.M)
    if [key for key, _ in stamps] != [b"foo", b"bar"] or list(pending) != ["foo", "bar"]:
        raise AssertionError((stamps, pending))
    origin = None
    for key, opened in stamps:
        pair = pending[key.decode()]
        if type(pair) is not list or len(pair) != 2 or any(type(x) is not int for x in pair):
            raise AssertionError((key, pair))
        if origin is None:
            origin = int(opened) - pair[0]
        if pair != [int(opened) - origin, timers["npm"] - origin]:
            raise AssertionError((opened, origin, pending, timers))


def embedded(npm, setup):
    '''test/lib/cli/exit-handler.js #1 and #31. Retain raw streams and reports.'''
    raw = BIN.parent / "exit-handler-raw"
    raw.mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(dir=raw))
    version = json.loads((npm / "package.json").read_bytes())["version"]
    for mode in ("debug", "timers"):
        with tempfile.TemporaryDirectory(prefix="exit-trace-", dir=npm.parent) as tmp:
            root = Path(tmp)
            child = setup(root)
            cwd = root / "prefix"
            (cwd / "package.json").write_text('{"name":"fixture","version":"1.0.0"}')
            row = {"kind": mode, "error": {"message": "Unknown error", "code": "ECODE",
                                           "stack": "Error: Unknown error"}}
            job = subprocess.run(guard([], [BIN / "dataProbe", "exitHandler"]), cwd=cwd, env=child,
                                 input=json.dumps([json.dumps(row)]).encode(), capture_output=True, timeout=30)
            target = work / mode
            target.mkdir()
            (target / "stdout").write_bytes(job.stdout)
            (target / "stderr").write_bytes(job.stderr)
            (target / "status").write_text(str(job.returncode))
            if job.returncode:
                raise AssertionError((target, job.returncode, job.stderr))
            result, = json.loads(job.stdout)
            stamp = result["id"]
            if (not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d_\d\d_\d\d_\d{3}Z", stamp) or
                    result != {"id": stamp, "code": int(mode == "debug"), "stdout": ""}):
                raise AssertionError((target, result))
            logs = root / "cache/_logs"
            debug = logs / f"{stamp}-debug-0.log"
            report = logs / f"{stamp}-timing.json"
            if sorted(logs.iterdir()) != [debug, report] or any(p.is_symlink() for p in (debug, report)):
                raise AssertionError((target, list(logs.iterdir())))
            shutil.copy2(debug, target)
            shutil.copy2(report, target)
            data = json.loads(report.read_bytes())
            argv = (["--fetch-retries", "0", "--cache", str(root / "cache"), "--loglevel", "silly",
                     "--color", "false", "--timing", "true"] if mode == "debug" else [])
            expected = {"id": stamp, "version": version, "command": argv, "logfiles": [str(debug)]}
            timers, pending = data["timers"], data["unfinishedTimers"]
            if (data["metadata"] != expected or list(timers) != [
                    "npm:load:configload", "config:load:flatten", "npm:load:mkdirpcache",
                    "npm:load:mkdirplogs", "npm:load:setTitle", "npm:load", "command:root", "npm"]
                    or any(type(t) is not int or t < 0 for t in timers.values())):
                raise AssertionError((target, expected, data))
            if mode == "debug":
                if pending != {}:
                    raise AssertionError((target, pending))
                node = subprocess.check_output(guard([], ["node", "--version"]), env=child,
                                               cwd=cwd, timeout=15).strip()
                check_debug(root, stamp, version, node, timers, debug.read_bytes(), job.stderr)
            else:
                check_pending(timers, pending, debug.read_bytes())


def check_exit_handler(npm, binary, isolated_env):
    launch_count = engines(npm, binary, isolated_env)
    exit_count = handlers(npm, isolated_env)
    embedded(npm, isolated_env)
    print(f"Startup and exit: {launch_count} Node engine comparisons and "
          f"{exit_count} embedded cases, 2 exact snapshots and unfinished timers match.")
