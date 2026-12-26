"""Check npm's update notification function against the callable Lean implementation.

No live CLI scheduling or timestamp write is enabled here. Both checks receive
the same clock, injected failure sequence and isolated loopback registry.
"""

from contextlib import ExitStack
import json
from pathlib import Path
import re
import subprocess
import tempfile

from check_cli import snapshot
from mock_registry import Registry, Reply
from reference import BIN, REVISION, SOURCE, export_reference, isolated_env
from test_ports import guard


ORACLE = r"""
const fs = require('node:fs')
const path = require('node:path')
const Module = require('node:module')
const { Chalk } = require('chalk')
const pacote = require('pacote')
const target = require.resolve('./lib/cli/update-notifier.js')
const input = JSON.parse(fs.readFileSync(0, 'utf8')).map(row => JSON.parse(row))
let item, events, stats, calls
const invalid = []
const load = Module._load
Module._load = function (request, parent) {
  if (parent?.filename === target) {
    if (request === 'ci-info') return { get isCI () { return item.ci } }
    if (request === 'node:fs/promises') return {
      async stat (file) {
        events.push(['stat', file])
        const stamp = item.mtimes[stats++]
        if (stamp === null) throw new Error('synthetic stat failure')
        if (stamp === undefined) invalid.push('unexpected stat')
        return { mtime: new Date(Number(stamp)) }
      },
      async writeFile () { invalid.push('early timestamp write') },
    }
    if (request === 'pacote') return {
      async manifest (spec, options) {
        events.push(['manifest', spec])
        if (options.cache !== false || options.defaultTag !== 'latest')
          invalid.push('incorrect cache or tag')
        if (item.failures.includes(String(calls++))) throw new Error('synthetic manifest failure')
        return pacote.manifest(spec, options)
      },
    }
  }
  return Reflect.apply(load, this, arguments)
}
const notify = require(target)
;(async () => {
  const out = []
  for (item of input) {
    events = []
    stats = calls = 0
    Date.now = () => Number(item.now)
    const options = {
      cache: path.join(item.cache, '_cacache'), global: item.global,
      registry: 'http://127.0.0.1:' + item.port + '/', nodeVersion: item.node,
      fetchRetries: 0, fetchTimeout: 10000,
    }
    const result = await notify({
      version: item.version, command: item.command, argv: item.argv,
      flatOptions: options, logChalk: new Chalk({ level: item.color ? 1 : 0 }),
      config: { get (key) {
        if (key !== 'update-notifier') invalid.push('unexpected config key ' + key)
        return item.enabled
      } },
    })
    if (fs.existsSync(path.join(item.cache, '_update-notifier-last-checked')))
      invalid.push('early timestamp file')
    out.push({ events, result })
  }
  if (invalid.length) throw new Error(JSON.stringify(invalid))
  console.log(JSON.stringify(out))
})()
"""


def pinned(path):
    return subprocess.check_output(["git", "--no-optional-locks", "-C", SOURCE,
                                    "show", f"{REVISION}:{path}"], timeout=15).decode()


def fixtures():
    """Use the original literals and preserve the duplicate version's last engine rule."""
    source = pinned("test/lib/cli/update-notifier.js")
    values = dict(re.findall(r"^const ([A-Z_]+) = ['\x60]([^'\x60]+)['\x60]", source, re.M))
    entries = re.findall(r"\[([A-Z_]+)\]:\s*\{\s*version:\s*([A-Z_]+),\s*"
                         r"engines:\s*\{\s*node:\s*'([^']+)'", source)
    if len(entries) != 12 or len(values) != 12 or any(left != right for left, right, _ in entries):
        raise AssertionError(("unexpected notifier fixture", values, entries))
    versions = {values[key]: {"version": values[key], "engines": {"node": node}}
                for key, _, node in entries}
    doc = {"_id": "npm", "name": "npm", "dist-tags": {"latest": values["CURRENT_VERSION"]},
           "access": "public", "versions": versions}
    raw = pinned("tap-snapshots/test/lib/cli/update-notifier.js.test.cjs")
    snapshots = dict(re.findall(r"exports\[\x60test/lib/cli/update-notifier.js TAP (.+?) "
                                r"> must match snapshot 1\x60\] = \x60\n(.*?)\n\x60", raw, re.S))
    if len(snapshots) != 13:
        raise AssertionError(("missing update snapshots", list(snapshots)))
    return values, doc, snapshots


def cases(v, snapshots):
    """IDs follow the original top-level and nested TAP declarations. 2 and 16 are groups."""
    now = 1700000000000
    day = 86400000
    beta = v["HAVE_BETA"]
    latest = v["CURRENT_VERSION"]
    next_version = v["NEXT_VERSION"]
    used = set()

    def sample(number, specs=("*",), *, message=None, failures=(), mtimes=None, status=200, **changes):
        data = dict(command="help", argv=[], version=latest, node="v24.0.0", color=False,
                    enabled=True, ci=False, offline=False, now=str(now), **{"global": False})
        data.update(changes)
        data["mtimes"] = [str(t) if t is not None else None for t in
                          ([0] * len(specs) if mtimes is None else mtimes)]
        data["failures"] = [str(i) for i in failures]
        if message:
            used.add(message)
        return number, data, specs, snapshots[message] if message else None, status

    yield sample(1)
    yield sample(3, (), enabled=False)
    for i, arg in [(4, "npm"), (5, "npm@latest")]:
        yield sample(i, (), command="install", argv=[arg], **{"global": True})
    yield sample(6)
    yield sample(7, mtimes=[None])
    yield sample(8, failures=[0])
    # The upstream mock provides only one response for this two-pass lookup.
    yield sample(9, ("*", "^" + next_version), version=next_version, failures=[1])
    yield sample(10, ("^" + v["CURRENT_BETA"],), version=v["CURRENT_BETA"])
    yield sample(11, (), ci=True)
    yield sample(12, (None,), mtimes=[now - day + 300000])
    yield sample(13, mtimes=[now - day - 300000])
    yield sample(14, (None,), mtimes=[now - day + 300000], version=beta)
    yield sample(15, version=v["NEXT_VERSION_ENGINE_COMPATIBLE_MINOR"], node="v1.0.0",
                 message="notification situation with engine compatibility")
    keys = ["HAVE_BETA", "NEXT_PATCH", "NEXT_MINOR", "CURRENT_PATCH", "CURRENT_MINOR", "CURRENT_MAJOR"]
    for i, key in enumerate(keys):
        current = v[key]
        specs = ("^" + current,) if i == 0 else ("*", "^" + current) if i < 3 else ("*",)
        for color in (False, True):
            label = "always" if color else "false"
            yield sample(17 + 2 * i + int(color), specs, version=current, color=color,
                         message=f"notification situations {current} - color={label}")
    if used != snapshots.keys():
        raise AssertionError(("unused pinned snapshot", used ^ snapshots.keys()))
    yield sample("at-one-day", (None,), mtimes=[now - day])
    yield sample("one-ms-over", mtimes=[now - day - 1])
    yield sample("future", (None,), mtimes=[now + 1])
    yield sample("next-current", ("*", "^" + next_version), version=next_version)
    yield sample("fresh-on-retry", ("*", None), version=next_version, mtimes=[0, now])
    yield sample("global-update", (), command="update", argv=["x", "npm@10"], **{"global": True})
    yield sample("local-install", command="install", argv=["npm"])
    yield sample("other-package", command="install", argv=["npm-cli"], **{"global": True})
    yield sample("server-failure", status=503)


def check_update_notifier(npm, env):
    values, doc, snapshots = fixtures()
    rows = list(cases(values, snapshots))
    if [n for n, *_ in rows if isinstance(n, int)] != [n for n in range(1, 29) if n not in (2, 16)]:
        raise AssertionError("incomplete notifier case list")
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp, ExitStack() as stack:
        base = Path(temp)
        settings = isolated_env(base)
        settings["PATH"] = env["PATH"]
        inputs, expected, servers, ports = [], [], [], []
        for number, data, specs, result, status in rows:
            def route(url, method, path, headers, body, status=status):
                if ((method, path, body) != ("GET", "/npm", b"") or
                        headers.get("pacote-req-type") != "packument" or
                        headers.get("pacote-pkg-id") != "registry:npm" or
                        any(key in headers for key in ("authorization", "cookie", "proxy-authorization"))):
                    raise AssertionError(("invalid update query", method, path, headers, body))
                return Reply(doc if status == 200 else {"error": "synthetic outage"}, status=status)

            server = stack.enter_context(Registry(route))
            port = server.server.server_port
            ports.append(port)
            cache = base / "cache" / str(number)
            cache.mkdir()
            data.update(cache=str(cache), port=str(port))
            inputs.append(json.dumps(data))
            events = []
            for spec in specs:
                events.append(["stat", str(cache / "_update-notifier-last-checked")])
                if spec is not None:
                    events.append(["manifest", "npm@" + spec])
            expected.append({"events": events, "result": result})
            count = sum(spec is not None for spec in specs) - len(data["failures"])
            servers.append((number, server, count))

        before = snapshot(base)
        expected_bytes = (json.dumps(expected, separators=(",", ":"), ensure_ascii=False) + "\n").encode()
        commands = [("npm", ["node", "--no-global-search-paths", "-e", ORACLE]),
                    ("vnpm", [BIN / "dataProbe", "updateNotifier"])]
        for label, cmd in commands:
            run = subprocess.run(guard(ports, cmd), input=json.dumps(inputs).encode(), cwd=npm,
                                 env=settings, capture_output=True, timeout=70)
            if run.returncode or run.stderr:
                raise AssertionError((label, run.returncode, run.stdout, run.stderr))
            results = json.loads(run.stdout)
            for actual, want, (number, server, count) in zip(results, expected, servers, strict=True):
                if actual != want or len(server.requests) != count:
                    raise AssertionError((label, number, actual, want, server.requests, count))
                server.requests.clear()
            if run.stdout != expected_bytes:
                raise AssertionError((label, "raw output", run.stdout, expected_bytes))
            if snapshot(base) != before:
                raise AssertionError((label, "notifier wrote before exit"))
    print(f"Update notifier: 26 upstream checks, {len(rows)-26} boundary cases, 13 exact snapshots.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vnpm-notifier-") as temp:
        root = Path(temp)
        export_reference(root / "npm")
        check_update_notifier(root / "npm", isolated_env(root))
