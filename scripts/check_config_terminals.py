"""Read npm configuration with stdout and stderr on independent terminals."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import errno
import json
from itertools import product
import os
from pathlib import Path
import pty
import re
import select
import shlex
import shutil
import subprocess
import tempfile
import termios
import time

from check_cli import Case, check_cases, fixture, snapshot, worker_count
from check_fetch import normalize_cache
from reference import BIN, REVISION, SOURCE
from test_ports import guard


def capture(args, cwd, env, tty, *, ports=(), observe=None, columns=(None, None)):
    # Keep TTY output processing enabled and compare the resulting bytes.
    readers = {}
    writers = []
    child = None
    data = [bytearray(), bytearray()]
    try:
        for i, enabled in enumerate(tty):
            r, w = pty.openpty() if enabled else os.pipe()
            readers[r] = i
            writers.append(w)
            if columns[i] is not None:
                termios.tcsetwinsize(w, (24, columns[i]))
                if termios.tcgetwinsize(w) != (24, columns[i]):
                    raise AssertionError(("terminal size", i, columns))
        child = subprocess.Popen(guard(ports, args), cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                 stdout=writers[0], stderr=writers[1])
        while writers:
            os.close(writers.pop())
        end = time.monotonic() + 40
        while readers:
            ready = select.select(list(readers), [], [], max(0, end - time.monotonic()))[0]
            if not ready:
                raise subprocess.TimeoutExpired(args, 40)
            for fd in ready:
                idx = readers[fd]
                try:
                    chunk = os.read(fd, 65536)
                except OSError as exc:
                    # Linux PTY masters return EIO after the last slave closes.
                    if exc.errno != errno.EIO or not tty[idx]:
                        raise
                    chunk = b""
                if chunk:
                    data[idx].extend(chunk)
                    if observe is not None:
                        observe(idx, bytes(data[idx]))
                else:
                    readers.pop(fd)
                    os.close(fd)
        code = child.wait(timeout=max(0, end - time.monotonic()))
        return code, bytes(data[0]), bytes(data[1])
    finally:
        if child is not None and child.poll() is None:
            child.kill()
            child.wait()
        for fd in [*readers, *writers]:
            os.close(fd)


def definition_cases():
    # Definition text is captured before loadDefaults parses it, so templates
    # and command output may intentionally show different spellings.
    for key, value, cmd in product(
        ("SHELL", "EDITOR", "VISUAL", "NO_COLOR", "LC_ALL", "TERM"),
        ("", "  ", " word ", "${HOME}/bin", "${FAKE?}", "${FAKE}", "vi arg", "0", "false", "dumb"),
        ("config get editor shell color unicode progress", "config list --json", "config edit --editor=/bin/true"),
    ):
        yield Case(cmd, env={key: value})


def progress_cases():
    # workspaces/config/lib/definitions/definitions.js progress and
    # test/lib/commands/config.js config edit. No interactive editor.
    for out, err, env, cmd in product([False, True], [False, True], [
        {}, {"TERM": "dumb"}, {"TERM": "xterm"}, {"TERM": "DUMB", "NO_COLOR": "1"},
        {"CI": "true"}, {"CI": "false"}, {"CI": "0"}, {"BUILD_NUMBER": "0"},
        {"CI": "false", "BUILD_ID": "active"}, {"GITHUB_ACTIONS": "true"}, {"CI": ""},
    ], ["config get progress", "get progress", "config get color progress unicode",
        "config get progress --progress", "config get progress --no-progress", "config list --json",
        "config edit --editor=/bin/true"]):
        yield (out, err), Case(cmd, env=env)

    for out, err, env, switches in product([False, True], [False, True], [
        {}, {"TERM": "dumb"}, {"TERM": "xterm"}, {"CI": "true"}, {"NO_COLOR": "1"},
    ], ["--silent", "--no-progress", "--progress", "--no-unicode", "--unicode --progress",
        "--progress --loglevel=error", "--progress --no-unicode", "--progress --silent",
        "--editor=/bin/false", "--editor=/bin/false --no-color", "--editor=/bin/false --json"]):
        yield (out, err), Case("config edit --editor=/bin/true " + switches, env=env)


def command_cases():
    # lib/commands/{ls,version,pkg,run-script,explain,fund}.js and
    # lib/utils/display.js. Both packages and the sole script are local.
    pkg = {
        "name": "app", "version": "1.0.0", "dependencies": {"sample": "^1.0.0"},
        "scripts": {"local": "node -p process.env.COLOR", "message": "echo fixture"},
    }
    child = {"name": "sample", "version": "1.1.0", "description": "Example",
             "funding": "https://example.invalid/project"}
    base = {"project/package.json": json.dumps(pkg), "project/node_modules/sample/package.json": json.dumps(child)}
    for out, err, (extra, env), cmd in product([False, True], [False, True], [
        ("", {}), ("--no-color", {}), ("--color=always", {}), ("", {"NO_COLOR": "1"}),
        ("--color", {"NO_COLOR": "1"}), ("--no-unicode", {"TERM": "dumb"}),
    ], [
        "version", "pkg get name version", "pkg get scripts", "run", "run local", "run missing",
        "ls", "ls --long", "ls --json", "ls sample", "ls absent", "explain sample", "explain absent",
        "fund", "fund --json", "config set unknown=bad", "config get name --force",
        "config get color progress --unknown-option", "root -g", "prefix", "test --if-present",
    ]):
        yield (out, err), Case(f"{cmd} {extra} --no-progress", env=env, files=base)


def detail_cases():
    # Machine-readable and human output on independent descriptors.
    pkg = {"name": "example", "version": "1.2.3", "scripts": {"color": "node -p process.env.COLOR"}}
    files = {"project/package.json": json.dumps(pkg),
             "project/left/package.json": json.dumps({"name": "pkg", "version": "1.2.3"}),
             "project/right/package.json": json.dumps({"name": "pkg", "version": "1.3.0"}),
             "project/left/hello.txt": "one\ntwo\n", "project/right/hello.txt": "one\nthree\n",
             "cache/_npx/abcd/package.json": json.dumps({"name": "sample", "version": "1.0.0"})}
    for out, err, flag, cmd in product([False, True], [False, True],
            ("", "--color", "--no-color", "--color=always"), [
        "diff --diff=./left --diff=./right", "diff --diff=./left --diff=./right --diff-name-only",
        "cache npx info abcd", "cache npx ls", "cache clean fake-cache-entry",
        "ls --package-lock-only", "explain --package-lock-only foo", "query :root --package-lock-only",
        "sbom --sbom-format=spdx --package-lock-only", "pkg get name --json", "version --json",
        "config get progress --bad-option", "run color --silent",
    ]):
        yield (out, err), Case(f"{cmd} {flag} --no-progress", files=files)


@dataclass(frozen=True)
class Overview(Case):
    columns: tuple[int | None, int | None] = (None, None)
    template: bytes | None = None


def overview_cases():
    # test/lib/npm.js "usage" > "set process.stdout.columns". Set the
    # window on the real descriptor and leave the terminal's CRLF intact.
    path = "tap-snapshots/test/lib/npm.js.test.cjs"
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""})
    rows = re.findall(
        rb"^exports\[`test/lib/npm\.js TAP usage set process\.stdout\.columns "
        rb"column width (\d+) > must match snapshot 1`\] = `\n([^`]+)\n`$", raw, re.M)
    widths = [0, 1, 10, 24, 40, 41, 75, 76, 90, 100]
    if sorted(int(w) for w, _ in rows) != widths:
        raise AssertionError(("unexpected overview snapshots", [w for w, _ in rows]))
    snapshots = {int(w): body for w, body in rows}
    for width in widths:
        for cmd in ("", "help", "--usage"):
            yield (True, False), Overview(cmd, env={"COLUMNS": "13"},
                                          columns=(width, None), template=snapshots[width])
    # stderr must not supply a width. Long help uses its own description
    # layout, independent of the short list's terminal width.
    for cmd in ("", "help", "--long", "help --long"):
        for widths in ((None, 24), (41, 100), (100, 41)):
            yield (widths[0] is not None, True), Overview(cmd, env={"COLUMNS": "42"}, columns=widths)


def compare_terminal(npm, binary, isolated_env, item, raw=None):
    tty, case = item
    columns = case.columns if isinstance(case, Overview) else (None, None)
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent, prefix="config-tty-") as temp:
        root = Path(temp) / "fixture"
        for command in (["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]):
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            start = time.time_ns() // 1_000_000
            output = capture([*command, *shlex.split(case.args)], cwd, env, tty, columns=columns)
            end = time.time_ns() // 1_000_000
            if isinstance(case, Overview) and case.template is not None:
                # Expand only the three placeholders in t.cleanSnapshot, then
                # add the CLI newline and the PTY's LF to CRLF conversion.
                version = json.loads((npm / "package.json").read_bytes())["version"]
                expected = case.template.replace(b"{VERSION}", version.encode())
                expected = expected.replace(b"{USERCONFIG}", os.fsencode(env["npm_config_userconfig"]))
                expected = expected.replace(b"{NPMROOT}", os.fsencode(npm))
                expected = (expected + b"\n").replace(b"\n", b"\r\n")
                if output[0] != (0 if case.args == "help" else 1) or output[1] != expected:
                    raise AssertionError(("overview snapshot", columns, command, case.args, expected, output))
            files = snapshot(root)
            if raw is not None:
                # Only the two local diff commands write tarball index records.
                dest = raw / ("vnpm" if results else "npm")
                rows = [row for name, val in files.items()
                        if "/_cacache/index-v5/" in name and val[0] == "file"
                        for row in val[2].split(b"\n") if row]
                keys = sorted(json.loads(row.split(b"\t", 1)[1])["key"] for row in rows)
                expected = [f"pacote:tarball:file:{cwd / side}" for side in ("left", "right")]
                files = normalize_cache(files, dest, start, end, pacote=True)
                if keys != expected:
                    raise AssertionError((dest, keys, expected))
                (dest / "stdout").write_bytes(output[1])
                (dest / "stderr").write_bytes(output[2])
                (dest / "exit").write_text(f"{output[0]}\n")
            results.append((*output, files))
            shutil.rmtree(root)
    if results[0] != results[1]:
        return tty, case, results[0], results[1]


def check_config_terminals(npm, binary, isolated_env):
    check_cases("Config environment defaults", list(definition_cases()), npm, binary, isolated_env)
    check_terminal_cases(npm, binary, isolated_env, "Help overview widths", list(overview_cases()))
    for label, cases in [("Config terminals", list(progress_cases())), ("Local colors", list(command_cases())),
                         ("Detail colors", list(detail_cases()))]:
        check_terminal_cases(npm, binary, isolated_env, label, cases)


def check_terminal_cases(npm, binary, isolated_env, label, cases):
    raw_dir = BIN.parent / "terminal-diff-raw"

    def check(row):
        i, item = row
        raw = None
        if item[1].args.startswith("diff "):
            raw_dir.mkdir(exist_ok=True)
            raw = Path(tempfile.mkdtemp(dir=raw_dir, prefix=f"{i}-"))
        return compare_terminal(npm, binary, isolated_env, item, raw)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        diffs = [x for x in pool.map(check, enumerate(cases)) if x]
    if diffs:
        raise AssertionError(diffs)
    print(f"{label}: {len(cases)} CLI cases match (exit, raw streams, filesystem).")
