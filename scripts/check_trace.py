"""CLI logging and timing, with original bytes kept for every comparison."""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from reference import BIN, REVISION, ROOT, SOURCE
from test_ports import guard


STAMP = re.compile(rb"\d{4}-\d{2}-\d{2}T\d{2}_\d{2}_\d{2}_\d{3}Z")
DURATION = re.compile(rb"Completed in (\d+)ms")
PACKAGE = {"project/package.json": '{"name":"test","version":"1.0.0"}\n'}
OLD = "2000-03-04T05_06_07_00"
LOGS = "cache/_logs/"


def logged(command, files=None, env=None, dirs=()):
    return Case(command, files={**PACKAGE, **(files or {})}, dirs=dirs,
                env={"npm_config_logs_max": None, **(env or {})})


def entry_cases():
    # test/lib/cli/entry.js "calling with --versions calls npm version with no args".
    # npm dispatches version but retains the original title and cooked argv.
    for flags in ("", " --loglevel=verbose", " --timing --loglevel=silly",
                  " --usage --timing --loglevel=silly"):
        yield logged("install or whatever --versions --json" + flags)
    # test/lib/npm.js "basic title setting". Keep scope and usage out of
    # the positional title, both when configured and when passed on argv.
    for level in ("notice", "verbose", "silly"):
        yield logged("ls", env={"npm_config_scope": "foo", "npm_config_usage": "true",
                                "npm_config_loglevel": level})
    for cmd in ("ls --scope=foo --usage", "root --help", "trust --help", "trust github --usage",
                "stage view --help", "completion --help"):
        for flags in ("", " --timing --loglevel=silly", " --silent", " --loglevel=silly --logs-max=0"):
            yield logged(cmd + flags)
    yield logged("ls --scope=foo --usage --timing --color=always")
    yield logged("wrong-command --usage --timing --loglevel=silly")


def subcommand_cases():
    # lib/base-cmd.js emits each retained warning before the inner timer.
    # npm.js uses the same timer key for both levels of a subcommand.
    for suffix in ("", " def456", " abc123", " --id abc123 abc123"):
        for mode in ("", " --timing --loglevel=silly", " --timing --logs-max=0",
                     " --timing --silent", " --json --color=always", " --loglevel=silly --logs-max=0"):
            yield logged("trust revoke --dry-run --id abc123" + suffix + mode)
    # Compare the raw failure diagnostics and timing files. The default
    # verbose stack of a failed JS command is specific to the Node runtime.
    for cmd in ("trust revoke --dry-run --id abc123 abc123 extra", "trust missing",
                "trust", "stage view bad", "stage view bad extra"):
        yield logged(cmd + " --timing --logs-max=0")


def cases():
    yield from subcommand_cases()
    yield from entry_cases()
    for command in ("prefix", "root", "get tag", "config get registry", "--version"):
        for level in ("silent", "warn", "http", "info", "verbose", "silly"):
            for colors in ("", " --heading=tool --color=always"):
                yield logged(f"{command} --loglevel={level}{colors}")
        for timing in ("--timing", "--timing --loglevel=silent", "--timing --color=always",
                       "--timing --loglevel=silly", "--timing --logs-max=0"):
            yield logged(f"{command} {timing}")
    for command in ("-h", "--help --loglevel=silly", "wrong-command --loglevel=verbose",
                    "wrong-command --timing", "completion --loglevel=silly", "completion --timing",
                    "prefix --logs-dir=../custom --loglevel=silly", "get tag -ddd",
                    "prefix --loglevel=silly --heading=", "get tag --loglevel=silly --logs-max=0",
                    "get tag --loglevel=silly --logs-max=-2", "ci --logs-max=-1",
                    "ci --logs-dir=package.json", "ci --logs-max=0", "root --logs-max=0"):
        yield logged(command)
    yield logged(["prefix", "--", "--test", "space here", 'a"b', "🦉"], env={"npm_config_loglevel": "verbose"})
    # test/lib/cli/entry.js "non-ascii dash". Record the error between
    # the load timer and command execution, including in silent debug logs.
    for flags in ([], ["--silent"], ["--force"], ["--loglevel=silly"], ["--timing"],
                  ["--timing", "--loglevel=silly"], ["--loglevel=silly", "--logs-max=0"],
                  ["--heading=tool", "--color=always"], ["--force", "--timing"]):
        yield logged(["root", *flags, "--", "\u2010not-a-dash", "ordinary", "\uff0dwide"])
    yield logged("prefix --timing --logs-max=0", dirs=(LOGS,))
    yield logged("root --loglevel=silly", env={"npm_config_logs_dir": "{BASE}/custom"})
    # workspaces/config/lib/index.js discovers the workspace root after
    # loading the builtin npmrc, before reading the project npmrc.
    files = {"project/package.json": '{"name":"root","workspaces":["a"]}',
             "project/a/package.json": '{"name":"a"}'}
    for flags in ("--loglevel=info", "--loglevel=silly", "--loglevel=info --color=always",
                  "--silent", "--workspaces=false --loglevel=silly"):
        yield Case(f"prefix {flags}", cwd="project/a", files=files, env={"npm_config_logs_max": None})
    for limit in (0, 1, 2, 5, 10):
        files = {f"{LOGS}{OLD}{i}Z-debug-0.log": str(i) for i in range(5)}
        files[f"{LOGS}{OLD}7Z-debug.log"] = "legacy"
        files[LOGS+"keep.log"] = "untouched"
        files[f"{LOGS}{OLD}1Z-timing.json"] = "{}"
        yield logged(f"get tag --logs-max={limit}", files, dirs=(f"{LOGS}{OLD}0Z-debug-3.log",))


def execute(command, args, cwd, env, raw, *, ports=()):
    start = time.time()
    p = subprocess.run(guard(ports, [*command, *args]), cwd=cwd, env=env,
                       capture_output=True, timeout=40)
    end = time.time()
    files = snapshot(cwd.parent)
    raw.mkdir()
    (raw / "stdout").write_bytes(p.stdout)
    (raw / "stderr").write_bytes(p.stderr)
    (raw / "status.json").write_text(json.dumps([p.returncode, start, end, args]))
    for key, entry in files.items():
        if entry[0] == "file":
            path = raw / "files" / key
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(entry[2])
    return p.returncode, p.stdout, p.stderr, files, start, end


def normalize(result):
    """Validate one invocation id and the measured durations before masking them."""
    code, out, err, files, start, end = result
    window = int((end-start)*1000) + 2
    times = set()
    durations = {}

    def clock(m):
        stamp = m[0]
        if stamp.startswith(OLD.encode()):
            return stamp
        instant = datetime.strptime(stamp.decode(), "%Y-%m-%dT%H_%M_%S_%fZ").replace(tzinfo=timezone.utc)
        assert start-.001 <= instant.timestamp() <= end, (start, stamp, end)
        times.add(stamp)
        return b"<RUN>"

    def elapsed(m):
        assert 0 <= int(m[1]) <= window, (m[0], window)
        return b"Completed in <MS>ms"

    def text(data):
        return DURATION.sub(elapsed, STAMP.sub(clock, data))

    observed = {}
    for path, entry in files.items():
        key = STAMP.sub(clock, path.encode()).decode()
        assert key not in observed
        if entry[0] == "file" and key.endswith("<RUN>-debug-0.log"):
            data = entry[2]
            assert data.startswith(b"0 verbose cli ") and data.endswith(b"\n")
            ids = [int(line.split(b" ", 1)[0]) for line in data.splitlines()]
            assert list(dict.fromkeys(ids)) == list(range(ids[-1]+1))
            durations = {k.decode(): int(t) for k, t in re.findall(
                rb"^\d+ timing (\S+) Completed in (\d+)ms$", data, re.M)}
            entry = (*entry[:2], text(data))
        if entry[0] == "file" and key.endswith("<RUN>-timing.json"):
            data = entry[2]
            info = json.loads(data)
            assert data == json.dumps(info, ensure_ascii=False, separators=(",", ":")).encode()+b"\n"
            assert not info["unfinishedTimers"]
            for ms in info["timers"].values():
                assert type(ms) is int and 0 <= ms <= window, (key, info, window)
            assert all(ms <= info["timers"]["npm"] for ms in info["timers"].values())
            clean = {**info, "timers": dict.fromkeys(info["timers"], "<MS>")}
            entry = (*entry[:2], STAMP.sub(clock, json.dumps(clean, ensure_ascii=False).encode()))
        observed[key] = entry
    if durations:
        timing, = (entry[2] for path, entry in files.items()
                   if path.endswith("-timing.json") and "/"+OLD not in path)
        assert durations == json.loads(timing)["timers"]
    stderr = text(err)
    assert len(times) <= 1, times
    return code, out, stderr, observed


def original(npm, target, wait):
    cmd = ["node", "--no-global-search-paths"]
    if wait:
        # Same load boundary as test/fixtures/mock-npm.js. Do not touch the
        # JS source, intercept filesystem calls or change any return values.
        barrier = target / "wait.cjs"
        barrier.write_text("""const Npm = require(require('node:path').resolve(process.argv[1], '../../lib/npm.js'))
const load = Npm.prototype.load
Npm.prototype.load = async function (...args) {
  const result = await load.apply(this, args)
  await Promise.all(this.unrefPromises)
  return result
}
""")
        cmd += ["--require", barrier]
    return [*cmd, npm / "bin/npm-cli.js"]


def compare(pair, npm, binary, isolated_env, work):
    index, case = pair
    args = shlex.split(case.args) if isinstance(case.args, str) else case.args
    results = []
    target = work / str(index)
    target.mkdir()
    with tempfile.TemporaryDirectory(dir=npm.parent) as d:
        root = Path(d) / "run"
        rotation = any(key.startswith(LOGS+OLD) for key in case.files)
        for name, cmd in (("npm", original(npm, target, rotation)),
                          ("vnpm", [binary])):
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            results.append(normalize(execute(cmd, args, cwd, env, target/name)))
            shutil.rmtree(root)
    want, got = results
    if want != got:
        failed = [key for key,x,y in zip(("exit","stdout","stderr"), want, got) if x != y]
        failed.extend(k for k in want[3].keys()|got[3].keys() if want[3].get(k) != got[3].get(k))
        raise AssertionError((target, args, failed))

def directory_conflicts():
    for flags in ("--cache=./block", "--cache=./block/child", "--cache=./block/child/a",
                  "--logs-dir=./block", "--logs-dir=./block/child", "--logs-dir=./block/child/a",
                  "--cache=./block --logs-dir=../custom", "--cache=./block/child --logs-dir=../custom"):
        for switch in ("--loglevel=silly", "--loglevel=verbose --logs-max=0",
                       "--loglevel=verbose --heading=tool --color=always", "--timing --loglevel=silly",
                       "--loglevel=info", "--loglevel=silent", "--timing --logs-max=0",
                       "--loglevel=silly --logs-max=-1", "--loglevel=silly --logs-max=0"):
            yield logged(f"prefix {flags} {switch}", files={"project/block": "keep"})


def check_directory_conflict(item, npm, binary, isolated_env, work):
    i, case = item
    args = shlex.split(case.args)
    target = work / f"blocked-{i}"
    target.mkdir()
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as d:
        root = Path(d) / "run"
        for name, cmd in (("npm", original(npm, target, False)), ("vnpm", [binary])):
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            result = normalize(execute(cmd, args, cwd, env, target / name))
            code, stdout, stderr, tree = result
            assert code == 0 and stdout == os.fsencode(cwd) + b"\n", target
            assert tree["project/block"] == ("file", 0o644, b"keep")
            results.append(result)
            shutil.rmtree(root)
    ref, actual = results
    # No stack is printed when the log directory is usable, logs are
    # disabled, or verbose events are hidden. Require full equality there.
    if ("--logs-dir=../custom" in args or any(a.startswith("--logs-max") for a in args)
            or not {"--loglevel=silly", "--loglevel=verbose"}.intersection(args)):
        assert ref == actual, target
        return 0
    # Node emits the readdir and npm call sites when formatting the
    # cleanup exception. Check their exact placement on the JS side.
    # Never add a fake frame to vnpm. Require every other byte to match.
    colored = "--color=always" in args
    pre = (b"\x1b[1mtool\x1b[22m \x1b[34mverbose\x1b[39m \x1b[94mlogfile\x1b[39m "
           if colored else b"npm verbose logfile ")
    [line] = [s for s in actual[2].splitlines() if s.startswith(
        pre + b"error cleaning log files Error: ENOTDIR: not a directory, scandir '")]
    assert line.endswith(b"' {") and b"    at async " not in actual[2], target
    js = npm / "lib/utils/log-file.js"
    assert js.read_bytes().splitlines()[193].index(b"await fs.readdir(") == 18
    site = rb"    at async Object\.readdir \(node:internal/fs/promises:[1-9]\d*:[1-9]\d*\)"
    if colored:
        site = re.escape(b"\x1b[90m") + site + re.escape(b"\x1b[39m")
    first = re.escape(pre) + site
    second = pre + b"    at async #cleanLogs (" + os.fsencode(js) + b":194:19) {"
    before, after = actual[2].split(line + b"\n")
    expected = (re.escape(before + line[:-2] + b"\n") + first + rb"\n" +
                re.escape(second + b"\n" + after))
    assert re.fullmatch(expected, ref[2]) and ref[:2] == actual[:2] and ref[3] == actual[3], target
    return 1


def check_log_snapshot():
    # lake test compares the full stream with this literal, including the
    # final LF. Lock the literal itself to the upstream TAP snapshot.
    path = "tap-snapshots/test/lib/utils/log-file.js.test.cjs"
    data = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""}, timeout=15)
    snapshots = re.findall(rb"^exports\[\x60test/lib/utils/log-file\.js TAP snapshot > "
                           rb"must match snapshot 1\x60\] = \x60\n([^\x60]*)\n\x60$", data, re.M)
    test = (ROOT / "Tests/TraceState.lean").read_bytes()
    literals = re.findall(rb'^private def expectedLog : String := r#"(.*?)"#$',
                          test, flags=re.M | re.S)
    if len(snapshots) != 1 or not snapshots[0].endswith(b"\n") or literals != snapshots:
        raise AssertionError((path, "Lean log snapshot diverged", len(literals), len(snapshots)))


def check_trace(npm, binary, isolated_env):
    check_log_snapshot()
    root = BIN.parent / "trace-raw"
    root.mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(dir=root))
    comparisons = list(cases())
    with ThreadPoolExecutor(worker_count()) as pool:
        list(pool.map(lambda pair: compare(pair, npm, binary, isolated_env, work),
                      enumerate(comparisons)))
    print(f"Logs: {len(comparisons)} CLI cases match (streams, status, debug files and timing).")
    with ThreadPoolExecutor(worker_count()) as pool:
        conflicts = list(pool.map(lambda pair: check_directory_conflict(pair, npm, binary, isolated_env, work),
                                  enumerate(directory_conflicts())))
    if len(conflicts) != 72 or sum(conflicts) != 18:
        raise AssertionError(("directory conflict coverage", len(conflicts), sum(conflicts)))
    print("Logs: 54 directory conflicts match and 18 Node-specific stack traces independently verified.")
    for case in comparisons:
        if any(k.startswith(LOGS+OLD) for k in case.files):
            plain_rotation(work, case, npm, isolated_env)
    check_usage_retention(work, npm, binary, isolated_env)
    check_failures(work,npm,binary,isolated_env)
    safeguards(work,binary,isolated_env)
    print("Logs: 5 asynchronous cleanups, 4 ci diagnostics, 14 safeguards and 32 concurrent writers checked.")


def check_usage_retention(work, npm, binary, isolated_env):
    # Usage exits before the asynchronous log cleanup. Do not apply the
    # separate rotation tests' wait-for-cleanup hook to these invocations.
    old = {f"{LOGS}{OLD}{i}Z-debug-0.log": f"keep {i}" for i in range(5)}
    for limit in (0, 1, 10):
        case = logged(f"root --help --logs-max={limit} --timing --loglevel=silly", old)
        target = work / f"usage-{limit}"
        target.mkdir()
        results = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as d:
            root = Path(d) / "fixture"
            for name, cmd in (("npm", original(npm, target, False)), ("vnpm", [binary])):
                root.mkdir()
                cwd, env = fixture(case, root, isolated_env)
                initial = snapshot(root)
                result = normalize(execute(cmd, shlex.split(case.args), cwd, env, target/name))
                code, _, err, files = result
                assert code == 0 and all(files[key] == initial[key] for key in old), target
                assert b"cleaning log files" not in err and b"command:root" not in err, target
                timers = json.loads(files[LOGS+"<RUN>-timing.json"][2])["timers"]
                assert "npm:load" in timers and "npm" in timers and "command:root" not in timers, target
                results.append(result)
                shutil.rmtree(root)
        assert results[0] == results[1], target
    print("Logs: 3 usage exits preserve existing logs and omit the command timer.")


def plain_rotation(work, case, npm, isolated_env):
    """The CLI can exit during cleanup. Only the oldest eligible prefix may disappear."""
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        cwd, env = fixture(case, Path(tmp), isolated_env)
        limit = int(case.args.split("=")[-1])
        start = snapshot(Path(tmp))
        raw = work / f"unmodified-{limit}"
        result = execute(original(npm, raw, False), shlex.split(case.args), cwd, env, raw)
        code, out, err, tree = normalize(result)
        assert (code, out, err) == (0, b"latest\n", b""), raw
        old = sorted(k for k in case.files if k.startswith(LOGS+OLD) and k.endswith(".log"))
        max_remove = max(0, len(old)-limit)
        missing = sorted(start.keys()-tree.keys())
        assert len(missing) <= max_remove and missing == old[:len(missing)], raw
        assert all(v == start[k] for k,v in tree.items() if k in start), raw
        new = tree.keys()-start.keys()
        assert new == ({LOGS+"<RUN>-debug-0.log"} if limit else set()), (new, raw)
        if limit:
            log = tree[LOGS+"<RUN>-debug-0.log"][2]
            assert b" verbose exit 0\n" in log and log.endswith(b" info ok\n")
            if missing:
                assert f"start cleaning logs, removing {max_remove} files".encode() in log
            if b"done cleaning log files" in log:
                assert len(missing) == max_remove, raw


def check_failures(work, npm, binary, isolated_env):
    """The JS stack and V8 heap figures are specific to the reference runtime."""
    for i,opts in enumerate(["", "--json", "--loglevel=error", "--loglevel=silent"]):
        case = logged("ci "+opts)
        target = work / f"failure-{i}"
        target.mkdir()
        results = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            for name, cmd in (("npm",original(npm,target,False)), ("vnpm",[binary])):
                root = Path(tmp) / "run"
                root.mkdir()
                cwd, env = fixture(case,root,isolated_env)
                result = execute(cmd,shlex.split(case.args),cwd,env,target/name)
                code, out, err, tree = normalize(result)
                assert code == 1, target
                path = LOGS+"<RUN>-debug-0.log"
                kind, mode, data = tree[path]
                assert kind == "file" and data.count(b" error code EUSAGE\n") == 1
                assert b" error The `npm ci` command can only install with an existing\n" in data
                assert data.count(b" verbose exit 1\n") == 1 and b" verbose code 1\n" in data
                assert data.endswith(b" error A complete log of this run can be found in: "+
                                     os.fsencode(root)+b"/"+path.encode()+b"\n"), target
                if name == "npm":
                    assert b"packumentCache heap:" in data and b"Arborist.loadVirtual" in data
                else:
                    assert b"Arborist.loadVirtual" not in data
                usage = [line.split(b" error",1)[1] for line in data.splitlines() if b" error" in line]
                # Fixed 12.2.3 "ci" without a lockfile. The first 97 lines have no
                # variable fields. Check their original bytes even in silent mode.
                assert len(usage) == 98
                body = b"".join(b"npm error"+line+b"\n" for line in usage[:-1])
                assert len(body) == 4106
                assert hashlib.sha256(body).hexdigest() == (
                    "89a1efc5e62c0d49a23d417fefc8bd46165b8534dccb775d85d64c9fb364313c")
                if "silent" not in opts:
                    assert err == body+b"npm error"+usage[-1]+b"\n"
                results.append((code, out, err, mode, usage, {k:v for k,v in tree.items() if k!=path}))
                shutil.rmtree(root)
        assert results[0] == results[1], target


def safeguards(work, binary, isolated_env):
    secrets = ["--otp=synthetic-3820", "--otp synthetic-3820", "-- --password=synthetic-3820",
               "--registry=https://x:synthetic-3820@invalid.test/", "-- --token synthetic-3820",
               "-- --//scope/:_authToken synthetic-3820", "-- https://host/?k=synthetic-3820"]
    for i, secret in enumerate(secrets):
        with tempfile.TemporaryDirectory() as d:
            case = logged("prefix --timing --loglevel=silly "+secret)
            cwd,env = fixture(case, Path(d), isolated_env)
            code, out, err, files, *_ = execute([binary], shlex.split(case.args), cwd, env, work/f"secret-{i}")
            logs = [v[2] for k,v in files.items() if v[0]=="file" and k.startswith(LOGS)]
            assert code == 0 and len(logs) == 2, (i,code,err)
            assert b'argv "***"\n' in err and b'title npm ***\n' in err
            assert b"synthetic-3820" not in b"".join([out,err,*logs]), i
            assert any(b'"command":["***"]' in data for data in logs)

    # The cooked vector alone marks this invocation private. A diagnostic
    # based on just the positional words would disclose the synthetic value.
    for i, flags in enumerate((["--logs-max=0"], ["--timing", "--loglevel=silly"])):
        with tempfile.TemporaryDirectory() as d:
            case = logged(["prefix", *flags, "--otp=demo", "--", "\u2010synthetic-3820"])
            cwd, env = fixture(case, Path(d), isolated_env)
            code, out, err, files, *_ = execute([binary], case.args, cwd, env, work/f"dash-private-{i}")
            logs = [v[2] for k, v in files.items() if v[0] == "file" and k.startswith(LOGS)]
            assert code == 0 and out == os.fsencode(cwd)+b"\n" and len(logs) == 2*i
            message = b"error arg Argument starts with non-ascii dash, this is probably invalid: ***\n"
            assert err.count(message) == 1 and sum(data.count(message) for data in logs) == i
            assert b"synthetic-3820" not in b"".join([out, err, *logs])

    # A value can be consumed by a command definition and also survive as a
    # positional. Keep the warning while hiding sensitive invocation details.
    for i, flags in enumerate((["--logs-max=0"], ["--timing", "--loglevel=silly"])):
        with tempfile.TemporaryDirectory() as d:
            word = "https://x:synthetic-3820@invalid.test/"
            case = logged(["trust", "revoke", "--dry-run", "--json", "--id", word, word, *flags])
            cwd, env = fixture(case, Path(d), isolated_env)
            code, out, err, files, *_ = execute([binary], case.args, cwd, env, work/f"positional-{i}")
            logs = [v[2] for k,v in files.items() if v[0]=="file" and k.startswith(LOGS)]
            assert code == 0 and not out and len(logs) == 2*i
            message = b'warn "***" is being parsed as a normal command line argument.\n'
            assert err.count(message) == 1 and sum(data.count(message) for data in logs) == i
            assert b"synthetic-3820" not in b"".join([out, err, *logs])

    link = f"{OLD}1Z-debug-0.log"
    hard = f"{OLD}2Z-debug-0.log"
    old = f"{OLD}3Z-debug-0.log"
    for i, (files, links, dirs) in enumerate([
            ({}, {}, (LOGS,)),
            ({"project/.npmrc":"logs-dir={BASE}/cache/_logs\n"}, {}, (LOGS,)),
            ({}, {"cache/_logs":"../elsewhere"}, ("elsewhere",))]):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            case = logged("prefix --logs-max=0",files,dirs=dirs)
            cwd,env = fixture(case,root,isolated_env)
            for k,v in links.items():
                (root/k).symlink_to(v)
            folder = root/LOGS
            original_file = root/"home/keep"
            original_file.write_bytes(b"persistent")
            (folder/link).symlink_to(original_file)
            os.link(original_file,folder/hard)
            (folder/old).write_bytes(b"old")
            (folder/("save-"+old)).write_bytes(b"backup")
            expected = snapshot(root)
            if i == 0:
                del expected[LOGS+old]
            code,out,err,tree,*_ = execute([binary],shlex.split(case.args),cwd,env,work/f"safe-{i}")
            assert (code,out,err) == (0,os.fsencode(cwd)+b"\n",b"")
            assert expected == tree and original_file.stat().st_nlink == 2

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        case = logged("prefix --logs-max=100")
        cwd,env = fixture(case,root,isolated_env)
        def invoke(_):
            p = subprocess.run(guard([], [binary, *shlex.split(case.args)]), cwd=cwd,env=env,
                               capture_output=True,timeout=40)
            assert (p.returncode,p.stdout,p.stderr) == (0,os.fsencode(cwd)+b"\n",b"")
        with ThreadPoolExecutor(worker_count()) as pool:
            list(pool.map(invoke,range(32)))
        logs = list((root/LOGS).glob("*"))
        assert len(logs) == 32
        raw = work / "concurrent"
        raw.mkdir()
        for log in logs:
            data = log.read_bytes()
            (raw/log.name).write_bytes(data)
            assert data.count(b"0 verbose cli ") == 1 and data.count(b" info ok\n") == 1
            assert data.endswith(b" info ok\n") and os.fsencode(log) in data
