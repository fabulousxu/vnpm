"""test/lib/commands/doctor.js. Restrict live traffic to loopback servers."""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from itertools import product
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cache_cli import populated
from check_cache_verify import validate_marker
from check_cli import Case, check_cases, fixture, snapshot, worker_count
from check_data import check_values
from check_registry_cli import check_registry_cases
from mock_registry import Reply
from reference import BIN, REVISION, SOURCE
from test_ports import guard


def check_algorithm(npm, env):
    versions = ["v16.20.2", "v20.2.0", "v23.2.0", "v24.2.0", "v25.0.0", "v26.1.1-rc.0"]
    feeds = [[], {}, [{"version": v, "lts": False} for v in versions]]
    feeds.extend([{"version": v, "lts": "series" if bit == "1" else False}
                  for v, bit in zip(versions, bits, strict=True)]
                 for bits in product("01", repeat=len(versions)))
    groups = [[], ["ping"], ["ping", "registry", "ping"], ["environment"], ["permissions", "cache"],
              ["unknown", "cache"], ["versions", "permissions"], ["connection", "versions"]]
    inputs = [json.dumps(dict(data=feed, current=v, windows=w, params=groups[i % len(groups)]))
              for i, feed in enumerate(feeds) for v in versions for w in (True, False)]
    check_values(npm, env, BIN / "dataProbe", "doctor", inputs, """
      require('pacote')
      const key = require.resolve('make-fetch-happen')
      require(key)
      let data
      require.cache[key].exports = async () => ({ json: async () => data })
      const doctor = require('./lib/commands/doctor.js').prototype
      ;(async () => {
        const out = []
        for (const s of inputs) {
          const row = JSON.parse(s)
          data = row.data
          Object.defineProperty(process, 'version', {value: row.current})
          Object.defineProperty(process, 'platform', {value: row.windows ? 'win32' : 'linux'})
          const actions = doctor.actions(row.params).map(c => c.title)
          let result
          try {
            result = [true, await doctor.getLatestNodejsVersion.call({npm: {flatOptions: {}}})]
          } catch (e) { result = [false, String(e)] }
          out.push([result, actions])
        }
        console.log(JSON.stringify(out))
      })()
    """)


GLOBAL = ("prefix/bin", "prefix/lib/node_modules")
WITH_BIN = {"PATH": "{BASE}/prefix/bin:" + str(Path(shutil.which("node")).parent) + ":/usr/bin:/bin"}


def no_git(args):
    return Case(args, env={"PATH": "{BASE}/prefix/bin"}, links={"prefix/bin/node": shutil.which("node")})


def controlled(cmd, *, env=None, files=None):
    # The fixture has a discoverable git and both bin directories. doctor
    # should inspect the executable, never invoke it or search the host PATH.
    return Case(cmd, env={"PATH": "{BASE}/tools:{BASE}/prefix/bin", **(env or {})},
                dirs=("prefix/lib/node_modules", "project/node_modules/.bin"),
                files={"prefix/bin/git": "#!/bin/sh\nexit 73\n",
                       "project/node_modules/testDir/testFile": "example", **(files or {})},
                executable=("prefix/bin/git",),
                links={"tools/node": shutil.which("node"), "project/node_modules/testLink": "./testDir"})


def cases():
    for group in ["git", "environment", "permissions"]:
        for flags in ["", " --silent", " --loglevel=info", " --loglevel=info --color=always"]:
            yield controlled("doctor " + group + flags)
    for args in ["unknown", "doctor", "environment", "permissions", "permissions environment",
                 "environment unknown environment"]:
        for flags in ["", " --json", " --silent", " --silent --json", " --color=always", " --loglevel=error"]:
            yield Case("doctor " + args + flags)
            yield Case("doctor " + args + flags, env=WITH_BIN, dirs=GLOBAL)
    for flags in [" --loglevel=error", " --silent", " --json --silent"]:
        yield no_git("doctor environment" + flags)
    for key in ["prefix/bin/sub/noexec", "project/node_modules/.bin/noexec", "prefix/lib/node_modules/file"]:
        for flags in ["", " --json", " --color=always"]:
            for executable in [(), (key,)]:
                yield Case("doctor permissions" + flags, files={key: "text"}, dirs=GLOBAL,
                           links={"prefix/bin/dangling": "absent"}, executable=executable)


def registry_cases():
    for cmd in ["ping", "connection", "registry", "ping connection registry", "registry --silent",
                "ping --color=always", "ping --json", "environment registry --json", "ping --fetch-retries=2"]:
        for status in [200, 400, 404, 500]:
            yield Case("doctor " + cmd), Reply({"error": "reason"}, status)
    yield Case("doctor ping"), Reply(b"not JSON")
    yield Case("doctor ping"), Reply({}, 200, {"npm-notice": "updating registry"})
    yield Case("doctor registry"), Reply({}, 500, {"npm-notice": "failure"})
    for challenge in ["OTP", "ipaddress", "Bearer", "Basic, otp", "basic"]:
        yield Case("doctor ping"), Reply({}, 401, {"www-authenticate": challenge})
    yield Case("doctor ping"), Reply(b"one-time pass required", 401)


def cache_cases(npm, env):
    files, dirs = populated(npm, env)
    broken = dict(files)
    for key, value in files.items():
        if "/content-v2/" in key:
            if value in ("v1", "{}"):
                del broken[key]
            elif value in ("v2", "bad json", "pre"):
                broken[key] += "corruption"
    for cmd in ["cache", "cache permissions", "cache --silent", "cache --color=always", "cache --json",
                "cache permissions environment --json"]:
        yield Case("doctor " + cmd)
        for data in [files, broken]:
            yield Case("doctor " + cmd, files=data, dirs=dirs)
    for data in [files, broken]:
        yield Case("doctor cache --loglevel=info", files=data, dirs=dirs, env={"PATH": "{BASE}/tools"},
                   links={"tools/node": shutil.which("node")})


def checked_times(stderr, start, end, marker, fetches):
    # The raw streams and marker are archived before validation. Replace
    # only wall timestamps and durations from these two diagnostic types.
    def stamp(match):
        value = datetime.fromisoformat(match[2].decode().replace("Z", "+00:00"))
        times[match[1]] = round(value.timestamp() * 1000)
        return match[0].replace(match[2], b"<time>")

    def elapsed(match):
        value = int(match[2])
        if value > end - start:
            raise AssertionError((match[0], start, end))
        if match[1] in durations:
            raise AssertionError(("duplicate duration", match[1]))
        durations[match[1]] = value
        return match[0][:match.start(2) - match.start()] + b"<duration>" + match[0][match.end(2) - match.start():]

    times, durations = {}, {}
    text, n = re.subn(rb'^npm info doctor   "(startTime|endTime)": "(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z)",?$',
                      stamp, stderr, flags=re.M)
    if n != 2 or not start <= times[b"startTime"] <= marker <= times[b"endTime"] <= end:
        raise AssertionError((times, marker, start, end))
    text = re.sub(rb'^npm info doctor     "([A-Za-z]+)": (\d+),?$', elapsed, text, flags=re.M)
    expected = {b"markStartTime", b"fixPerms", b"garbageCollect", b"rebuildIndex", b"cleanTmp",
                b"writeVerifile", b"markEndTime", b"total"}
    if durations.keys() != expected or durations[b"total"] != times[b"endTime"] - times[b"startTime"]:
        raise AssertionError((times, durations))
    if sum(durations.values()) - durations[b"total"] > end - start:
        raise AssertionError((durations, start, end))
    text, count = re.subn(rb'^npm http fetch GET 200 https://registry\.npmjs\.org(/-/ping|/npm) (\d+)ms',
                          elapsed, text, flags=re.M)
    if count != fetches:
        raise AssertionError((count, fetches, stderr))
    return text


def check_local(npm, env, binary, isolated_env):
    samples = list(cache_cases(npm, env)) + [no_git("doctor environment")]

    def compare(item):
        i, case = item
        cli = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
        results = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            root = Path(tmp) / "fixture"
            for label, command in [("npm", cli), ("vnpm", [binary])]:
                root.mkdir()
                cwd, opts = fixture(case, root, isolated_env)
                start = time.time_ns() // 1_000_000
                r = subprocess.run([*command, *shlex.split(case.args)], cwd=cwd, env=opts,
                                   capture_output=True, timeout=40)
                end = time.time_ns() // 1_000_000
                files = snapshot(root)
                raw = BIN.parent / "doctor-raw" / f"{i}-{label}"
                raw.mkdir(parents=True, exist_ok=True)
                (raw / "stdout").write_bytes(r.stdout)
                (raw / "stderr").write_bytes(r.stderr)
                if "cache" in case.args:
                    validate_marker(files, start, end, raw)
                    if "--loglevel=info" in case.args:
                        marker = int((raw / "_lastverified").read_bytes())
                        r.stderr = checked_times(r.stderr, start, end, marker, 0)
                results.append((r.returncode, r.stdout, r.stderr, files))
                shutil.rmtree(root)
        a, b = results
        if "cache" not in case.args:
            # JS stack frames are intentionally not fabricated in Lean.
            warning = b"npm warn doctor getGitPath Error: not found: git\n"
            if not (a[0] == b[0] == 1 and a[1] == b[1] and a[3] == b[3] and
                    a[2].startswith(warning) and b[2].startswith(warning) and
                    b"at async Doctor.getGitPath" in a[2] and b"code: 'ENOENT'" in a[2] and
                    b"at async" not in b[2] and a[2].endswith(b[2][len(warning):])):
                raise AssertionError((a[:3], b[:3]))
        elif a != b:
            diff = [k for k in a[-1].keys() | b[-1].keys() if a[-1].get(k) != b[-1].get(k)]
            raise AssertionError((i, case.args, a[:3], b[:3], diff[:3]))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(samples)))
    print(f"doctor cache: {len(samples)-1} repairs match. Missing git stack difference confirmed separately.")


def doctor_snapshots():
    path = f"{REVISION}:tap-snapshots/test/lib/commands/doctor.js.test.cjs"
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE, "cat-file", "blob", path],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}).decode()
    items = re.findall(r"^exports\[\x60test/lib/commands/doctor.js TAP ([^\x60\n]+)\x60\] = \x60\n(.*?)\n\x60$",
                       raw, re.M | re.S)
    if len(items) != raw.count("exports[") or len(dict(items)) != len(items):
        raise AssertionError("unexpected doctor TAP inventory")
    return {key: value.replace("\\\x60", "\x60") for key, value in items}


def terminal_logs(text, color):
    # mock-npm groups messages by level and omits the heading and level.
    # Reapply those prefixes to every line of the pinned messages. In the
    # selected snapshots the sole error is the final command summary.
    rows = iter(text.splitlines())
    if next(rows) != "Object {":
        raise AssertionError(text)
    logs = {}
    for level in ("error", "info", "warn"):
        logs[level] = []
        label = '  "' + level + '": Array ['
        line = next(rows)
        if line == label + "],":
            continue
        if line != label:
            raise AssertionError(line)
        while (line := next(rows)) != "  ],":
            if line == "    String(":
                while (line := next(rows)) != "    ),":
                    if not line.startswith("      "):
                        raise AssertionError(line)
                    logs[level].append(line[6:])
            else:
                if not line.startswith('    "') or not line.endswith('",'):
                    raise AssertionError(line)
                logs[level].append(json.loads(line[4:-1]))
    if list(rows) != ["}"] or logs["warn"] or (color and logs["error"]):
        raise AssertionError(text)
    info = "\x1b[1mnpm\x1b[22m \x1b[36minfo\x1b[39m " if color else "npm info "
    return ("".join(info + msg.replace("/u001b", "\x1b") + "\n" for msg in logs["info"]) +
            "".join("npm error " + msg + "\n" for msg in logs["error"]))


def check_doctor_snapshots(npm, isolated_env):
    # The live TLS test covers the actual filesystem and transport. Here
    # inject the process and cache observations from test/lib/commands/doctor.js.
    expected = doctor_snapshots()
    facts = dict(npm="1.0.0", latest="1.0.0", node="v1.0.0", registry="https://registry.npmjs.org/",
                 releases=[dict(version="v2.0.1", lts=False), dict(version="v2.0.0", lts=False),
                           dict(version="v1.0.0", lts="NpmTestium")],
                 git="/path/to/git", prefix="{CWD}/prefix", **{"global": "{CWD}/global"},
                 loglevel="info", color="false", args=[],
                 stats=dict(badContentCount=0, reclaimedCount=0, missingContent=0, verifiedContent=0))
    invalid = dict(code="ERR_INVALID_URL", message="Invalid proxy URL")
    samples = [
        ("all clear", "output", 0, {}),
        ("all clear in color", "everything is ok in color", 0, dict(color="always")),
        ("silent success", "output", 0, dict(loglevel="silent")),
        ("silent errors", "output", 1, dict(loglevel="silent", args=["ping"],
                                            pingError=dict(code="E404", message="404 Not Found"))),
        ("ping exception with code", "ping failure", 1, dict(pingError=dict(code="TEST", reason="Test Error"))),
        ("ping exception without code", "ping failure", 1, dict(pingError=dict(reason="Test Error"))),
        ("bad proxy", "output", 1, dict(proxy="ssh://npmjs.org", pingError=invalid,
                                        npmError=invalid, nodeError=invalid)),
        ("discrete checks git", "output", 0, dict(args=["git"])),
    ]
    inputs = [json.dumps({"fixture": facts | extra}) for _, _, _, extra in samples]
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        env = isolated_env(Path(tmp))
        env["PATH"] = str(Path(tmp) / "tools")
        result = subprocess.check_output(guard([], [BIN / "dataProbe", "doctor"]), cwd=npm,
                                         env=env, input=json.dumps(inputs).encode(), timeout=30)
    raw = BIN.parent / "doctor-raw"
    raw.mkdir(parents=True, exist_ok=True)
    (raw / "probe.json").write_bytes(result)
    for (key, title, code, extra), actual in zip(samples, json.loads(result), strict=True):
        output = expected[f"{key} > {title} 1"]
        if output:
            # joinedOutput omits the blank line emitted after each check.
            output = re.sub(r"\n(?=Checking |Verifying cache contents )", "\n\n", output) + "\n\n"
        logs = terminal_logs(expected[f"{key} > logs 1"], extra.get("color") == "always")
        if actual != [code, output, logs]:
            raise AssertionError((key, [code, output, logs], actual))
    print(f"doctor: {len(samples)} injected observation sets match pinned TAP output and logs.")


def check_doctor(npm, env, binary, isolated_env):
    check_algorithm(npm, env)
    check_doctor_snapshots(npm, isolated_env)
    check_cases("doctor groups", list(cases()), npm, binary, isolated_env)
    check_registry_cases("doctor", list(registry_cases()), npm, binary, isolated_env)
    check_local(npm, env, binary, isolated_env)
