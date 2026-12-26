"""Compare open-url and read-user-info with disposable recording adapters."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from threading import Event
import time

from account_terminal import paired
from check_cli import Case
from check_data import check_values
from check_login import ENTER
from mock_registry import Reply, compare_results
from offline_pair import pair
from reference import REVISION, SOURCE


# Run the actual fixed utility modules. Nothing outside this Node child sees
# the in-memory reader, synthetic TTY, event emitter or replacement for open.
ORACLE = r"""
const assert = require('node:assert/strict')
const {EventEmitter} = require('node:events')
const readline = require('node:readline/promises')
const {input, output, log} = require('proc-log')
const spawn = require('@npmcli/promise-spawn')
const {definitions} = require('@npmcli/config/lib/definitions')
const nopt = require('nopt')
const validator = require('npm-user-validate')
const email = validator.email
let item, events, controller, closed
input.read = input.start = fn => fn()
output.standard = text => events.push(['output', text+'\n'])
output.buffer = value => output.standard(JSON.stringify(value, null, 2))
log.warn = message => events.push(['warn', message])
spawn.open = async (url, opts) => {
  assert.deepEqual(opts, { command: null })
  events.push(['open', url, opts.command])
  if (item.failure || item.missing) {
    throw Object.assign(new Error(item.failure || 'Opener failed'), {code:item.missing ? 127 : 1})
  }
}
readline.createInterface = () => {
  const rl = new EventEmitter()
  rl.close = () => { closed = true }
  rl.question = (prompt, {signal}) => {
    events.push(['question', prompt])
    if (!item.event) return Promise.resolve('')
    return new Promise((resolve, reject) => {
      if (item.event === 'SIGINT') queueMicrotask(() => rl.emit('SIGINT'))
      if (item.event === 'abort') {
        signal.addEventListener('abort', () => reject(new DOMException('abort', 'AbortError')))
        queueMicrotask(() => controller.abort())
      }
    })
  }
  return rl
}
const reader = require('read')
reader.read = async options => {
  assert(!options.silent)
  if (!item.answers.length) throw new Error('No answer')
  events.push(['read', options.prompt, options.default])
  return item.answers.shift() || options.default
}
const {openUrl, openUrlPrompt} = require('./lib/utils/open-url.js')
const user = require('./lib/utils/read-user-info.js')
async function check(raw) {
  item = JSON.parse(raw)
  events = []
  if (item.kind === 'email') {
    validator.email = item.mock ?
      s => s.startsWith('invalid') ? new Error('invalid email') : null : email
    try {
      const value = await user.email(item.prompt, item.initial)
      return [events, value, null]
    } catch (e) {
      return [events, null, e.message]
    }
  }
  process.stdin.isTTY = process.stdout.isTTY = item.tty !== false
  const browser = typeof item.browser === 'string' ?
    nopt({browser:definitions.browser.type}, {}, ['--browser='+item.browser], 0).browser :
    item.browser ?? null
  const npm = {config:{get:key => ({browser, json:!!item.json})[key]}}
  controller = new AbortController()
  closed = false
  let error
  try {
    if (item.kind === 'direct') await openUrl(npm, item.url, item.title)
    else await openUrlPrompt(npm, item.url, item.title, item.prompt, {signal:controller.signal})
  } catch (e) { error = e }
  assert.equal(closed, events.some(e => e[0] === 'question'))
  if (item.snapshot) {
    const actual = events.filter(e => e[0] === 'output').map(e => e[1]).join('')
    assert.equal(actual, item.snapshot)
  }
  return [events, error ? 1 : 0, error ? 'npm error '+error.message+'\n' : '']
}
;(async () => {
  const answers = []
  for (const raw of inputs) answers.push(await check(raw))
  console.log(JSON.stringify(answers))
})()
"""


def open_url_cases():
    # Snapshot addresses are inert strings passed only to recording functions.
    source = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "show",
        REVISION + ":tap-snapshots/test/lib/utils/open-url.js.test.cjs",
    ]).decode()
    snapshots = dict(re.findall(
        r"exports\[`test/lib/utils/open-url\.js TAP (.*?) > [^\n]*?`\] = `\n([^`]+)`", source))
    if len(snapshots) != 6:
        raise AssertionError("unexpected open-url snapshots")
    url = "https://www.npmjs.com"
    ftp = "ftp://www.npmjs.com"

    def case(kind, address=url, snapshot=None, **kw):
        row = dict(kind=kind, url=address, title="npm home", prompt="prompt", **kw)
        if snapshot:
            row["snapshot"] = snapshots.pop("open url " + snapshot)
        return row

    yield case("prompt", tty=False)
    yield case("prompt", browser=True, snapshot="prompt opens a url")
    yield case("prompt", browser="firefox")
    yield case("prompt", json=True, snapshot="prompt prints json output")
    yield case("prompt", ftp)
    yield case("prompt", event="abort")
    yield case("prompt", failure="Opener failed")
    yield case("prompt", missing=True, snapshot="prompt does not error when opener cannot find command")
    yield case("prompt", event="SIGINT")
    yield case("direct")
    yield case("direct", ftp)
    yield case("direct", "file:///usr/local/bin/ls")
    yield case("direct", "git+ssh://user@host:repo.git")
    yield case("direct", url + "/|cat")
    yield case("direct", browser="chrome")
    disabled = "prints where to go when browser is disabled"
    yield case("direct", browser=False, snapshot=disabled)
    yield case("direct", browser=False, json=True, snapshot=disabled + " and json is enabled")
    yield case("direct", missing=True, snapshot="prints where to go when given browser does not exist")
    if snapshots:
        raise AssertionError(snapshots)
    # The prompt validates raw URLs even when disabled or non-interactive.
    for opts in ({"browser": False}, {"tty": False}, {"browser": "0"}):
        for address in (ftp, url + "/|cat"):
            for kind in ("direct", "prompt"):
                yield case(kind, address, **opts)


def email_cases():
    # test/lib/utils/read-user-info.js #5 and #6 supply this validator.
    good = "foo@bar.baz"
    yield dict(kind="email", answers=[good], mock=True)
    yield dict(kind="email", answers=["invalid@bar.baz", good], mock=True, prompt=None, initial=None)
    yield dict(kind="email", answers=[""], initial=good, prompt="address: ")
    yield dict(kind="email", answers=["bad", "", good])
    yield dict(kind="email", answers=["bad"])
    for value in ("", " @x.y ", "  " + good + "\ufeff", "@x.y", "a@b.", "a@.c", "a@..",
                  "a@...", "a@b@c.de", "é@例.子", "a\n@b.c", "a@b.\nc", "a@b.c\r",
                  "a@b.c\u2028", "a@b\u2029.c", "x" * 250 + "@x.y", "x" * 251 + "@x.y",
                  "😀" * 125 + "@x.y", "😀" * 125 + "z@x.y"):
        yield dict(kind="email", answers=[value, good])


def recording_case(args, code, data=None):
    # Only node, sh and the temporary recorders exist on this PATH. Distinct
    # names make nopt's Boolean conversion observable. None means real ENOENT.
    files = dict(data or {})
    names = ["firefox", "chrome"] + (["xdg-open"] if code is not None else [])
    for name in names:
        files["bin/" + name] = (
            '#!/bin/sh\n'
            f'printf "{name}:%s:%s\\n" "$#" "$1" >> "$HOME/opened"\n'
            f'exit {code or 0}\n')
    return Case(args, files=files, executable=tuple("bin/" + name for name in names),
                links={"bin/node": shutil.which("node"), "bin/sh": "/bin/sh"},
                env={"PATH": "{BASE}/bin"})


def direct_viewer(npm, binary, isolated_env):
    address = "https://viewer.invalid/|cat"
    encoded = b"https://viewer.invalid/%7Ccat"
    data = {"project/package.json": json.dumps(dict(name="example", version="1.0.0", homepage=address))}
    cases = [("--browser=chrome", 0), ("--browser=firefox", 0), ("--no-browser", 0),
             ("", 127), ("--json", 127), ("", None), ("--json", None)]
    for i, (options, code) in enumerate(cases):
        case = recording_case("docs " + options, code, data)
        expected, actual = pair(npm, binary, isolated_env, case, i)
        if expected != actual:
            raise AssertionError((options, code, expected, actual))
        status, stdout, stderr, files = expected
        attempted = code is not None and options != "--no-browser"
        record = files.get("home/opened")
        if status or stderr or (bool(record) != attempted) or (
                attempted and record[2] != b"xdg-open:1:" + encoded + b"\n"):
            raise AssertionError((options, code, status, stderr, record))
        fallback = code != 0 or options == "--no-browser"
        if (encoded in stdout) != fallback or (not fallback and stdout):
            raise AssertionError((options, code, stdout))
    return len(cases)


def prompt_viewer(npm, binary, isolated_env, options, code, action):
    polling, submitted = Event(), Event()

    def reset():
        polling.clear()
        submitted.clear()

    def respond(url, method, path, headers, body):
        if (method, path) == ("POST", "/-/v1/login"):
            return Reply({"loginUrl": url + "enter", "doneUrl": url + "poll"})
        if (method, path) != ("GET", "/poll"):
            raise AssertionError((method, path))
        polling.set()
        if not submitted.wait(8):
            raise AssertionError("no terminal reply")
        time.sleep(.28)
        return Reply({"token": "synthetic-session-only"})

    def key(root, child, source):
        if not polling.wait(8):
            raise AssertionError("polling did not start")
        os.write(source, action)
        submitted.set()

    case = recording_case("login --color=false " + options, code)
    (want, extra), (got, extra2) = paired(
        npm, binary, isolated_env, case, respond, [(ENTER, key)], reset=reset)
    compare_results(str((options, code, action)), want, got)
    status, stdout, stderr, files, requests = want
    record = files.get("home/opened")
    attempted = action == b"\r" and code is not None
    if extra or extra2 or len(requests) != 2 or bool(record) != attempted:
        raise AssertionError((extra, extra2, requests, record))
    if attempted and not re.fullmatch(rb"xdg-open:1:http://127\.0\.0\.1:[0-9]+/enter\n", record[2]):
        raise AssertionError(record)
    canceled = action == b"\x03"
    if status != int(canceled or code == 1) or (b"npm error canceled\n" in stderr) != canceled:
        raise AssertionError((status, stdout, stderr))
    fallback = b"Browser unavailable. Please open the URL manually"
    if (fallback in stdout) != (code in (127, None) and not canceled):
        raise AssertionError(stdout)
    if fallback in stdout:
        logged = stdout.index(b"Logged in on ")
        if (stdout.index(fallback) > logged) != ("--json" in options):
            raise AssertionError(stdout)


def check_user_prompts(npm, binary, isolated_env, probe):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        base = Path(td)
        env = isolated_env(base)
        # A recording adapter must never fall through to a system viewer.
        (base / "bin").mkdir()
        (base / "bin/node").symlink_to(shutil.which("node"))
        env["PATH"] = str(base / "bin")
        cases = [*open_url_cases(), *email_cases()]
        check_values(npm, env, probe, "userPrompts", list(map(json.dumps, cases)), ORACLE, deny_tcp=True)
    count = direct_viewer(npm, binary, isolated_env)
    for flags in ("", "--json"):
        for code, action in ((0, b"\r"), (1, b"\r"), (127, b"\r"), (None, b"\r"), (0, b"\x03")):
            options = flags + (" --browser=firefox" if code == 0 else "")
            prompt_viewer(npm, binary, isolated_env, options, code, action)
            count += 1
    print(f"Viewer selection, fallback and interruption: {count} CLI cases match.")
