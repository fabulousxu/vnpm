"""Foreground terminal handoff and delayed, read-only registry responses."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shlex
import shutil
import tempfile
from threading import Event
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_config_terminals import capture, check_terminal_cases
from check_registry_colors import Registry, compare_results, read_only
from reference import BIN


CLEAR = b"\x1b[1G\x1b[0K"
DOTS = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
LINES = "-\\|/"


def children():
    # @npmcli/run-script/lib/run-script-pkg.js uses input.start() for
    # inherited stdio. No shell snippets from packages are loaded.
    pkg = {"name": "t", "version": "1.0.0", "scripts": {
        "demo": "sleep .5 && echo hi", "bad": "exit 2", "series": "echo yes",
        "preseries": "echo before", "postseries": "echo after",
    }}
    files = {"project/package.json": json.dumps(pkg)}
    for flags, action in product([
        "--progress --no-color", "--progress --no-unicode", "--progress --unicode",
        "--progress --silent", "--no-progress",
    ], ["run demo", "run bad", "run series", "init --yes", "init --yes --json"]):
        inputs = files if action.startswith("run") else {}
        yield (True, True), Case(f"{action} {flags}", files=inputs)
    # A custom editor gets the whole terminal for longer than the timeout.
    editor = {"project/local-editor": "#!/bin/sh\nsleep .5\nexit 0\n"}
    for flags in ("--progress", "--no-progress", "--progress --no-unicode"):
        yield (True, True), Case(f"config edit --editor=./local-editor {flags}",
                                files=editor, executable=tuple(editor))


def requests():
    both = (True, True)
    for unicode, cmd in product([False, True], ["view p name", "view p --json", "view missing",
                                               "view missing --json"]):
        flag = "--unicode" if unicode else "--no-unicode"
        yield both, Case(f"{cmd} --progress --no-color {flag}", env={"CI": "true"}), unicode
    for tty, env, flag in [
        ((False, True), {}, "--progress"), ((True, False), {}, "--progress"),
        (both, {}, "--no-progress"), (both, {"TERM": "dumb"}, "--progress"),
        (both, {}, "--progress --silent"), (both, {"CI": "true"}, ""),
    ]:
        yield tty, Case(f"view p name --no-color {flag}", env=env), None


def checked_frames(raw, unicode, release, elapsed, stdout, where):
    """Check every frame, accounting for write-induced repeats and timers.

    A redraw can advance or repeat the displayed glyph. Timers must advance.
    All frames up to the server's barrier are timers. Compare the exact
    diagnostic records separately after checking their frame boundaries.
    """
    symbols = DOTS if unicode else LINES
    period = 80 if unicode else 130
    frames = [(c.encode() + CLEAR, i) for i, c in enumerate(symbols)]
    repeats, lengths, lines = [0], [0], []
    previous = advances = 0
    rest = raw
    while rest:
        frame = next(((text, i) for text, i in frames if rest.startswith(text)), None)
        if frame:
            text, idx = frame
            if idx == (previous + 1) % len(symbols):
                advances += 1
            elif idx == previous and advances >= release:
                repeats[-1] += 1
            else:
                raise AssertionError(("unexpected progress frame", where, previous, rest))
            previous = idx
            lengths[-1] += 1
            rest = rest[len(text):]
        else:
            line, sep, rest = rest.partition(b"\r\n")
            if not sep or not line.startswith(b"npm error ") or b"\x1b" in line:
                raise AssertionError(("unexpected diagnostic", where, line))
            lines.append(line + sep)
            repeats.append(0)
            lengths.append(0)
    # Initial timer(s), then one redraw per log write. Buffered JSON is
    # emitted before the footer. A success without logs has one stdout write.
    expected = [0] + [1] * len(lines)
    if stdout:
        if lines:
            if not lines[-1].startswith(b"npm error Log files were not written"):
                raise AssertionError(("missing error footer", where, lines))
            expected[-2] += 1
        else:
            expected[0] += 1
    if (release < 4 or lengths[0] < release + expected[0] or
            any(got < need for got, need in zip(lengths, expected, strict=True)) or
            any(got > limit for got, limit in zip(repeats, expected, strict=True)) or
            200 + (advances - 1) * (period - 1) > elapsed + 3):
        raise AssertionError((where, release, lengths, expected, repeats, elapsed, raw))
    return b"".join(lines)


def delayed(npm, binary, isolated_env, item, dest):
    tty, case, unicode = item
    results = []
    barrier = Event()

    def service(*args):
        answer = read_only(*args)
        if unicode is None:
            time.sleep(.45)
        elif not barrier.wait(timeout=8):
            raise AssertionError(("missing live frames", dest))
        return answer

    with Registry(service) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        base = Path(tmp) / "fixture"
        for name, command in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                              ("vnpm", [binary])]:
            base.mkdir()
            cwd, env = fixture(case, base, isolated_env)
            env.update(server.env())
            server.requests.clear()
            barrier.clear()
            release = 0
            observed = []
            start = time.monotonic_ns()

            def observe(fd, data):
                nonlocal release
                elapsed = (time.monotonic_ns() - start) // 1_000_000
                observed.append([elapsed, fd, len(data)])
                # A frame is visible before the erase bytes arrive.
                if fd == 1 and unicode is not None and not barrier.is_set():
                    symbols = DOTS if unicode else LINES
                    count = sum(data.count(c.encode()) for c in symbols)
                    if count >= 4:
                        release = count
                        barrier.set()

            code, out, err = capture([*command, *shlex.split(case.args)], cwd, env, tty,
                                     ports=[server.server.server_port], observe=observe)
            elapsed = (time.monotonic_ns() - start) // 1_000_000
            where = dest / name
            where.mkdir()
            (where / "stdout").write_bytes(out)
            (where / "stderr").write_bytes(err)
            (where / "events.json").write_text(json.dumps({
                "args": case.args, "tty": tty, "env": case.env, "exit": code,
                "elapsed": elapsed, "release": release, "reads": observed,
            }))
            if len(server.requests) != 1:
                raise AssertionError(("request count", where, server.requests))
            if unicode is None:
                if b"\x1b" in err:
                    raise AssertionError(("disabled progress", where, err))
            else:
                err = checked_frames(err, unicode, release, elapsed, out, where)
            results.append((code, out, err, snapshot(base), list(server.requests)))
            shutil.rmtree(base)
    compare_results(f"{item} {dest}", *results)


def check_progress(npm, binary, isolated_env):
    check_terminal_cases(npm, binary, isolated_env, "Foreground display", list(children()))
    raw = BIN.parent / "progress-raw"
    raw.mkdir(exist_ok=True)

    def check(row):
        i, item = row
        delayed(npm, binary, isolated_env, item, Path(tempfile.mkdtemp(dir=raw, prefix=f"{i}-")))

    cases = list(requests())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(cases)))
    print(f"Progress: {len(cases)} delayed CLI cases match (live frames, streams, exit, files, requests).")
