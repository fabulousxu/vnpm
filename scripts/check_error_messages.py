"""Compare structured error-message.js records on synthetic, offline-only inputs."""

from itertools import product
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from check_cli import snapshot
from check_data import json_equal
from reference import REVISION, SOURCE
from test_ports import guard


# Only fixed stack strings from the upstream test cross the process boundary.
# Compare ordinary Error objects as well as the string and plain object cases.
# Do not persist the synthetic inputs.
ORACLE = r"""
const fs = require('node:fs')
const path = require('node:path')
const assert = require('node:assert/strict')
const { errorMessage } = require('./lib/utils/error-message.js')
const { jsonError } = require('./lib/utils/output-error.js')
const inputs = JSON.parse(fs.readFileSync(0, 'utf8'))
const platform = Object.getOwnPropertyDescriptor(process, 'platform')
const results = inputs.map(d => {
  const verbose = []
  const listen = (level, ...args) => {
    assert.equal(level, 'verbose')
    assert.equal(args.length, 1)
    verbose.push(args[0])
  }
  const suppliedStack = Object.hasOwn(d.error, 'stack')
  const er = Object.hasOwn(d.error, 'message')
    ? Object.assign(new Error(d.error.message), d.error) : d.error
  const npm = {
    prefix: path.dirname(d.project), command: d.command, loaded: d.cache !== undefined,
    version: d.versions.npm, config: { get (key) {
      assert.equal(key, 'cache')
      assert.ok(npm.loaded)
      return d.cache
    } },
  }
  try {
    if (d.windows) {
      Object.defineProperty(process, 'platform', { ...platform, value: 'win32' })
    }
    process.on('log', listen)
    const m = errorMessage(er, npm)
    assert.deepStrictEqual(m.files, [])
    assert.equal(m.json, undefined)
    const view = jsonError(m, { loaded: true, config: { get: k => k === 'json' } })
    // Error.message and Error.stack are non-enumerable. Preserve the
    // fixture's fields when the actual Error is an argument of a row.
    const project = rows => rows.map(row => row.map(v => {
      if (v !== er || !(er instanceof Error)) return v
      return { ...er, message: er.message, ...(suppliedStack && { stack: er.stack }) }
    }))
    return { summary: project(m.summary), detail: project(m.detail), verbose,
      message: er.message ?? null, stack: suppliedStack ? er.stack : null,
      jsonSummary: view.summary, jsonDetail: view.detail }
  } finally {
    process.off('log', listen)
    Object.defineProperty(process, 'platform', platform)
  }
})
process.stdout.write(JSON.stringify(results))
"""



# Preserve the reference implementation and inspect its three arguments.
# Lean receives the explanation input, never the reference text.
PEER_ORACLE = r"""
const assert = require('node:assert/strict')
const { errorMessage } = require('./lib/utils/error-message.js')
const explanation = require('./lib/utils/explain-eresolve.js')
const { Chalk } = require('chalk')
const er = Object.assign(new Error('could not resolve'), JSON.parse(require('node:fs').readFileSync(0, 'utf8')))
const npm = { logChalk: new Chalk({ level: 3 }), noColorChalk: new Chalk({ level: 0 }) }
const report = explanation.report
let observed
explanation.report = (...args) => {
  assert.equal(observed, undefined)
  assert.equal(args.length, 3)
  assert.equal(args[0], er)
  assert.equal(typeof args[1], 'function')
  assert.equal(typeof args[2], 'function')
  assert.equal(args[1], npm.logChalk)
  assert.equal(args[2], npm.noColorChalk)
  assert.notEqual(args[1].level, 0)
  assert.equal(args[2].level, 0)
  observed = report(...args)
  return observed
}
try {
  const m = errorMessage(er, npm)
  assert.deepStrictEqual(m.summary, [['ERESOLVE', 'could not resolve']])
  assert.deepStrictEqual(m.detail, [['', ''], ['', observed.explanation]])
  assert.deepStrictEqual(m.files, [['eresolve-report.txt', observed.file]])
  assert.equal(m.json, undefined)
  assert.ok(observed.explanation.includes('\x1b['))
  assert.ok(!observed.file.includes('\x1b['))
  process.stdout.write(JSON.stringify(observed))
} finally {
  explanation.report = report
}
"""


def check_peer_message(node, binary, call):
    owner = {"name": "app", "version": "1.0.0"}
    edge = {"type": "peer", "name": "host", "spec": "2",
            "from": {"name": "plugin", "version": "1.0.0", "whileInstalling": owner}}
    value = {"code": "ERESOLVE", "edge": edge,
             "current": {"name": "host", "version": "1.0.0", "location": "node_modules/host"}}
    observed = json.loads(call([*node, "-e", PEER_ORACLE], json.dumps(value).encode()))
    data = json.dumps([json.dumps(dict(method="report", color=True, value=value))]).encode()
    actual, = json.loads(call([binary, "explainErrors"], data))
    if not json_equal(observed, actual):
        raise AssertionError("ERESOLVE report or color mode differs")


def pinned(env, path):
    return subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env=env | {"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}, timeout=20)


def inputs(root, env, versions):
    source = pinned(env, "test/lib/utils/error-message.js").decode()
    table = source.split("const codes = [", 1)[1].split("]", 1)[0]
    codes = re.findall(r"'(E[A-Z0-9_]+)'", table)
    if len(codes) != 23 or len(set(codes)) != 23:
        raise AssertionError("changed simple error-code table")
    stack = re.search(r"const stack = '([^']+)'", source)[1]
    if stack != "dummy stack trace":
        raise AssertionError("unexpected fixed stack literal")
    project = root / "project/package.json"
    project.write_bytes(pinned(env, "test/fixtures/merge-conflict.json"))
    ordinary = root / "other/package.json"
    ordinary.parent.mkdir()
    ordinary.write_text("not even slightly json")
    other = project.with_name("blerg.json")
    other.write_text("not even slightly json")
    cache = env["npm_config_cache"]

    def record(error, *, path=project, loaded=True, command="", windows=False):
        d = dict(error=error, project=str(path), contents=path.read_text(), versions=versions,
                 command=command, windows=windows)
        if loaded:
            d["cache"] = cache
        if not windows:
            d.update(uid=str(os.getuid()), gid=str(os.getgid()))
        return d

    fields = dict(message="foo", path="/some/path", pkgid="some@package", stack=stack)
    simple = dict(fields, file="/some/file")
    for code in codes:
        yield record(dict(simple, code=code), command="audit")
    origin = "https://person:fixture@example.invalid/"
    yield record(dict(simple, code="ENOAUDIT", message="Error at registry: " + origin,
                      stack=stack + " at " + origin), command="audit")
    yield record(dict(simple, code="EBADENGINE"), loaded=False)
    yield record(dict(fields, code="ENOENT"))
    yield record(dict(simple, code="ENOLOCK"))
    yield record({"message": "error object"})
    yield record("error string")
    child = dict(message="cmd err", cmd="some command", signal="SIGYOLO", args=list("args"),
                 stdout="stdout", stderr="stderr")
    yield record(child)
    yield record(dict(child, args=[*child["args"], origin]))
    for windows, loaded, at_source, at_dest in product([True, False], repeat=4):
        src = cache if at_source else "/not/cache/dir"
        dest = cache if at_dest else "/not/cache/dir"
        yield record(dict(code="EACCES", message="whoopsie", path=src + "/path",
                          dest=dest + "/dest", stack=stack), loaded=loaded, windows=windows)
    for path in [project, ordinary, other]:
        yield record(dict(code="EJSONPARSE", message="conflicted" if path == project else "not json",
                          path=str(path)), path=ordinary if path == ordinary else project)
    yield record(dict(code="E401"))
    for challenge in ['PickACardAnyCard realm=friday, charset="UTF-8"', 'WashYourHands, charset="UTF-8"']:
        yield record(dict(code="E401", message="challenge!", headers={"www-authenticate": [challenge]}))
    for pkgid in ["yolo", "x" * 215, "node_modules", origin + "not-found"]:
        yield record(dict(code="E404", message="404 not found", pkgid=pkgid))


def check_error_messages(npm, binary, isolated_env):
    if npm.resolve().is_relative_to(SOURCE):
        raise ValueError("error-message checks require a private npm export")
    with tempfile.TemporaryDirectory(dir=npm.parent, prefix="diagnostic.") as tmp:
        root = Path(tmp)
        env = isolated_env(root)
        node = ["node", "--no-global-search-paths"]

        def call(cmd, data=b""):
            result = subprocess.run(guard([], cmd), cwd=npm, env=env, input=data,
                                    capture_output=True, timeout=45)
            if result.returncode or result.stderr:
                raise AssertionError(f"error-message probe failed with status {result.returncode}")
            if b":fixture@" in result.stdout:
                raise AssertionError("unmasked synthetic password in diagnostic")
            return result.stdout

        versions = dict(node=call([*node, "-p", "process.version"]).decode().strip(),
                        npm=json.loads((npm / "package.json").read_bytes())["version"])
        records = list(inputs(root, env, versions))
        before = snapshot(root)
        js = json.loads(call([*node, "-e", ORACLE], json.dumps(records).encode()))
        if snapshot(root) != before:
            raise AssertionError("reference error formatter changed fixture files")
        data = json.dumps([json.dumps(d) for d in records]).encode()
        lean = json.loads(call([binary, "errorMessage"], data))
        if snapshot(root) != before:
            raise AssertionError("Lean error formatter changed fixture files")
        for i, (want, got, item) in enumerate(zip(js, lean, records, strict=True), 1):
            if not json_equal(want, got):
                raise AssertionError(f"error-message record {i} differs")
            error = item["error"]
            if isinstance(error, dict) and error.get("code") == "EACCES":
                inside = any(error[k].startswith(env["npm_config_cache"]) for k in ("path", "dest"))
                logged = not item["windows"] and "cache" in item and inside
                if got["verbose"] != ([error["stack"]] if logged else []):
                    raise AssertionError("unexpected verbose permission log")
        check_peer_message(node, binary, call)
        if snapshot(root) != before:
            raise AssertionError("peer error formatter changed fixture files")
        if len(records) != 57:
            raise AssertionError("missing error-message records")
        print(f"Error messages: {len(records)} structured diagnostics and the ERESOLVE report match.")
