"""test/lib/commands/doctor.js. Restrict live traffic to loopback servers."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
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
from reference import BIN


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


def cases():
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


def check_doctor(npm, env, binary, isolated_env):
    check_algorithm(npm, env)
    check_cases("doctor groups", list(cases()), npm, binary, isolated_env)
    check_registry_cases("doctor", list(registry_cases()), npm, binary, isolated_env)
    check_local(npm, env, binary, isolated_env)
