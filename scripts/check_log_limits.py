"""npm#load, LogFile.load and #cleanLogs, before and after validation."""

from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import tempfile

from check_cli import Case, fixture, worker_count
from check_data import check_values
from check_trace import execute, normalize, original, LOGS, OLD
from reference import BIN, isolated_env


def forms():
    values = ("true", "false", "null", "undefined", "abc", "", "-1.2", "1.2",
              "Infinity", "-Infinity", "NaN", "0")
    # Null and booleans in INI arrive as non-strings. An empty environment
    # variable is absent, while an empty INI value converts to number zero.
    for value in values:
        yield None, value, value in ("", "1.2", "Infinity"), value in values[:5] or value == "NaN"
    for value in values:
        yield "logs-max=" + value + "\n", None, value in ("true", "1.2", "Infinity"), value in (
            "undefined", "abc", "NaN")
    for form, creates, nan in (("logs-max[]=2\n", True, False), ("logs-max[]=0\n", False, False),
                               ("logs-max[]=1\nlogs-max[]=2\n", False, True),
                               ("logs-max[]=test\n", False, True), ("[logs-max]\nx=y\n", False, False)):
        yield form, None, creates, nan


def limits():
    initial = {f"{LOGS}{OLD}{i}Z-debug-0.log": "keep\n" for i in range(3)}
    for form, value, creates, nan in forms():
        for existing in (False, True):
            files = dict(initial) if existing else {}
            if form is not None:
                files["home/.npmrc"] = form
            for args in (["prefix"], ["--version"], ["config", "list", "--json"], ["get", "logs-max"],
                         ["prefix", "--timing"], ["get", "_auth", "--json"],
                         ["config", "get", "_auth", "--json"], ["prefix", "--loglevel=silly"]):
                # The name of the protected setting is the only input. No value is supplied.
                case = Case(args, files=files, env={"npm_config_logs_max": value})
                has_log = creates and args != ["--version"]
                if has_log and "_auth" in args:
                    kind = "redacted"
                elif form == "[logs-max]\nx=y\n" and "--loglevel=silly" in args:
                    kind = "stack"
                else:
                    kind = "direct"
                # As in test/fixtures/mock-npm.js, wait for old files only
                # when removal is possible. NaN never removes a file. Its
                # warning and completion order use an unmodified process.
                # A non-coercible section fails before dispatch, except
                # on the version shortcut. Both protected reads always fail.
                invalid = form == "[logs-max]\nx=y\n" and args != ["--version"]
                expected_code = int(invalid or "_auth" in args)
                yield case, existing and not nan, has_log, kind, expected_code


def check_stack(npm, ref, actual, trace, wait):
    assert ref[:2] == actual[:2] == (1, b"") and ref[3] == actual[3], trace
    marker = b"npm verbose stack TypeError: Cannot convert object to primitive value\n"
    before, after = actual[2].split(marker)
    assert after.startswith(b"npm error Cannot convert object to primitive value\n"), trace
    assert actual[2].count(b"npm verbose exit 1\n") == 2, trace
    script = os.fsencode(npm / "lib/npm.js")
    entry = os.fsencode(npm / "lib/cli/entry.js")
    lead = b"npm verbose stack     at "
    barrier = trace / "wait.cjs"
    assert barrier.exists() == wait, trace
    extra = b""
    if wait:
        assert barrier.read_text().splitlines()[3] == "  const result = await load.apply(this, args)"
        extra = lead + b"async Npm.load (" + os.fsencode(barrier) + b":4:18)\n"
    stack = (lead + b"#load (" + script + b":141:37)\n" +
             lead + b"async Npm.load (" + script + b":76:14)\n" + extra +
             lead + b"async module.exports (" + entry + b":36:37)\n")
    assert ref[2] == before + marker + stack + after, trace


def check_redaction(npm, case, ref, actual, trace):
    """Check each complete log. The native tool masks arguments and has no JS call stack."""
    assert ref[0] == 1 and ref[:3] == actual[:3], trace
    summary = "The _auth option is protected, and cannot be retrieved in this way"
    assert json.loads(ref[1]) == {"error": {"summary": summary, "detail": ""}}, trace
    others = []
    logs = []
    for result in (ref, actual):
        files = dict(result[3])
        typ, mode, data = files.pop(LOGS + "<RUN>-debug-0.log")
        others.append((typ, mode, files))
        logs.append(data.decode().splitlines(keepends=True))
    assert others[0] == others[1], trace
    js, native = logs
    assert js[:7] == native[:7], trace
    assert js[7] == "7 verbose title npm " + " ".join(case.args[:-1]) + "\n", trace
    assert js[8] == "8 verbose argv " + " ".join(map(json.dumps, case.args)) + "\n", trace
    assert native[7:9] == ["7 verbose title npm ***\n", '8 verbose argv "***"\n'], trace
    assert "_auth" not in "".join(native), trace
    [pos] = [i for i, line in enumerate(native) if " verbose cwd " in line]
    assert js[9:pos] == native[9:pos] and native[pos-1].endswith(" done cleaning log files\n"), trace
    lines = [
        f"Error: {summary}",
        f"    at Config.get ({npm}/lib/commands/config.js:202:15)",
        f"    at Config.exec ({npm}/lib/commands/config.js:138:20)",
        f"    at {npm}/lib/npm.js:312:81",
        f"    at Object.start ({npm}/node_modules/proc-log/lib/index.js:101:21)",
        f"    at Npm.execCommandClass ({npm}/lib/npm.js:311:19)",
        f"    at async Npm.exec ({npm}/lib/npm.js:194:9)",
        f"    at async module.exports ({npm}/lib/cli/entry.js:72:5)",
    ]
    expected = [f"{pos} verbose stack {line}\n" for line in lines]
    expected.append(f"{pos+1} error {summary}\n")
    assert len(native[pos:]) == 7 and native[-1].endswith("<RUN>-debug-0.log\n"), trace
    for i, line in enumerate(native[pos:], pos):
        num, body = line.split(" ", 1)
        assert int(num) == i, trace
        expected.append(f"{i+2} {body}")
    assert js[pos:] == expected, trace


def check_limits(npm, binary):
    root = Path(tempfile.mkdtemp(prefix="config-log-limits-", dir=BIN.parent))

    def compare(item):
        i, (case, wait, has_log, kind, expected_code) = item
        trace = root / str(i)
        trace.mkdir()
        results = []
        with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
            base = Path(temp) / "fixture"
            for name, cmd in (("npm", original(npm, trace, wait)), ("vnpm", [binary])):
                base.mkdir()
                cwd, env = fixture(case, base, isolated_env)
                results.append(normalize(execute(cmd, case.args, cwd, env, trace / name)))
                shutil.rmtree(base)
        ref, actual = results
        for result in results:
            assert result[0] == expected_code, (trace, case, expected_code, result[:3])
            assert (LOGS + "<RUN>-debug-0.log" in result[3]) == has_log, trace
        if kind == "redacted":
            check_redaction(npm, case, ref, actual, trace)
        elif kind == "stack":
            check_stack(npm, ref, actual, trace, wait)
        else:
            assert ref == actual, (case, trace)
        return kind, actual[0]

    with ThreadPoolExecutor(worker_count()) as pool:
        counts = Counter(pool.map(compare, enumerate(limits())))
    # 29 forms, two initial directories, two protected commands. One
    # unusable section adds five *other* failures per initial directory.
    failures = 29 * 2 * 2 + 5 * 2
    expected = {("direct", 0): 464 - failures, ("direct", 1): failures - 28 - 2,
                ("redacted", 1): 28, ("stack", 1): 2}
    if counts != expected:
        raise AssertionError(("logs-max coverage", counts))
    print("Log limits: 434 direct pairs, 28 protected diagnostics and 2 JS stack traces checked.")


def check_log_numbers(npm, env, binary):
    # Raw values reach the comparisons before command validation. JS uses
    # ordinary subtraction and the integer conversion in Array.slice.
    values = [None, True, False, [], [None], ["0"], [" 3 "], [1, 2], {}, "",
              "Infinity", "-Infinity", "NaN", "true", "null", "0b100", "0x1f", "-0",
              "1e-324", "5e-324", "-4.94e-324", "1e300", "1e99999", "1e-99999",
              "9007199254740993", "0.9999999999999999", "1.0000000000000002"]
    values.extend(f"{sign}{whole}.{frac}" for sign in ("", "-")
                  for whole in (0, 1, 2, 3, 5, 17, 99, 999, 4294967295)
                  for frac in ("0", "0000000000001", "1", "2", "335", "5", "99", "999999999999999"))
    values.extend(f"{n}e{p}" for n in ("-9", "1", "2.2250738585072014", "5.1", "9.99")
                  for p in (-324, -308, -18, -14, -8, -2, 0, 1, 10, 15, 22, 120, 307, 309))
    sizes = (0, 1, 2, 3, 4, 5, 7, 16, 23, 128, 1023, 2048, 1048575, 4294967295)
    inputs = [json.dumps([str(size), value]) for size in sizes for value in values]
    check_values(npm, env, binary, "logLimit", inputs, r"""
      console.log(JSON.stringify(inputs.map(input => {
        const [size, value] = JSON.parse(input)
        const n = Number(size)
        const toDelete = n - value
        const end = Math.min(n, Math.trunc(toDelete) || 0)
        return [value > 0, value <= 0, toDelete <= 0 ? null : [String(toDelete), end]]
      })))
    """, deny_tcp=True)
