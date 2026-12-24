"""Verify local terminal and viewer transitions without opening a real browser."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import re
import shlex
import shutil
import tempfile
import time

from check_cli import fixture, snapshot, worker_count
from check_config_terminals import capture
from check_fund import viewer_case
from check_progress import CLEAR, DOTS, LINES
from reference import BIN


def viewers():
    # lib/utils/open-url.js, lib/commands/{help,docs,fund,edit}.js.
    # The only programs in PATH are local stubs, sh and the fixed node.
    pkg = {"name": "example", "version": "1.0.0", "homepage": "https://example.invalid/info",
           "funding": "https://example.invalid/thanks", "bugs": "https://example.invalid/bugs",
           "repository": "https://example.invalid/test.git"}
    files = {"project/package.json": json.dumps(pkg),
             "project/node_modules/example/package.json": json.dumps(pkg)}
    for flag in ["--progress --no-color", "--progress --no-unicode", "--no-progress"]:
        for action, code in product(["docs .", "docs . --json", "bugs .", "repo .", "fund .", "fund . --json"],
                                    (0, 127, 3)):
            yield (True, True), viewer_case(f"{action} {flag} --browser=custom", files, code=code)
        for action in ["docs .", "fund .", "bugs . --json", "repo . --json"]:
            yield (True, True), viewer_case(f"{action} {flag} --no-browser", files)
        for action, code in product(["edit example --ignore-scripts", "edit example --ignore-scripts --json"],
                                    (0, 3)):
            case = viewer_case(f"{action} {flag} --editor=custom", files, code=code)
            yield (True, True), case
        for action in ["exec --call='echo ok'", "exec --call='exit 2'", "explore example -- echo ok"]:
            yield (True, True), viewer_case(f"{flag} {action}", files)


def manuals():
    for flag, action, code in product(["--progress --no-color", "--progress --no-unicode", "--no-progress"],
                                     ["help whoami", "help whoami --json", "help whoami --viewer=woman",
                                      "help whoami --viewer=browser", "help whoami --viewer=browser --no-browser"],
                                     (0, 127, 3)):
        case = viewer_case(f"{action} {flag}", {}, code=code)
        case.links.update({"bin/man": "custom", "bin/emacsclient": "custom"})
        yield (True, True), case
        if action.endswith("--no-browser"):
            # Both orders matter: nopt's [Boolean,String] browser type
            # consumes an immediately following double-hyphen option.
            last = action.removesuffix(" --no-browser")
            other = viewer_case(f"{last} {flag} --no-browser", {}, code=code)
            other.links.update({"bin/man": "custom", "bin/emacsclient": "custom"})
            yield (True, True), other


def verify_switches(npm, binary, isolated_env):
    # Observe the effective values without opening a viewer. Check both
    # implementations against the same option parsing contract.
    for flag in ["--no-progress", "--progress --no-color", "--progress --no-unicode"]:
        for first in [False, True]:
            options = f"--no-browser {flag}" if first else f"{flag} --no-browser"
            case = viewer_case("config get browser progress --viewer=browser " + options, {})
            active = first or flag != "--no-progress"
            want = f"browser={str(first).lower()}\r\nprogress={str(active).lower()}\r\n".encode()
            for cmd in (["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]):
                with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
                    cwd, env = fixture(case, Path(temp), isolated_env)
                    actual = capture([*cmd, *shlex.split(case.args)], cwd, env, (True, True))
                    if actual != (0, want, b""):
                        raise AssertionError((options, want, actual))


def split_frames(data, alphabet):
    frames = [(char.encode() + CLEAR, i) for i, char in enumerate(alphabet)]
    groups, logs = [[]], []
    while data:
        frame = next(((s, i) for s, i in frames if data.startswith(s)), None)
        if frame:
            s, i = frame
            groups[-1].append(i)
            data = data[len(s):]
        else:
            row, sep, data = data.partition(b"\r\n")
            if not sep or b"\x1b" in re.sub(rb"\x1b\[[0-9;]{0,8}m", b"", row):
                raise AssertionError(("incomplete control sequence", row))
            logs.append(row + sep)
            groups.append([])
    return groups, b"".join(logs)


def phase(groups, writes, width, resumed):
    # Advances are either periodic ticks or writes after the deadline.
    # Only writes can repeat the displayed character. Returning from a
    # viewer starts at index one, regardless of the frame at suspension.
    prev = None
    advances = 0
    for i, (group, count) in enumerate(zip(groups, writes, strict=True)):
        if (resumed or prev is not None) and len(group) < count + int(resumed and i == 0):
            return None
        repeats = 0
        for n in group:
            if n == (1 if prev is None else (prev + 1) % width):
                advances += 1
            elif n == prev:
                repeats += 1
            else:
                return None
            prev = n
        if repeats > count:
            return None
    if resumed and not advances:
        return None
    return advances


def timing(groups, script, opened, stdout, period, width, elapsed):
    # exec/explore write notices before input.start. Viewer commands
    # call input.start first and report diagnostics after input.end.
    # A visible initial frame costs 200ms. A resumed first frame is immediate.
    writes = [0] + [1] * (len(groups)-1)
    if script:
        if len(groups) != 3:
            raise AssertionError(("expected both script notices", groups))
        boundary = len(groups)-1
    else:
        if stdout:
            writes[-2 if len(groups) > 1 else 0] += 1
        boundary = 0
    if not opened and not script:
        if not any(groups):
            return True
        # The output write itself cannot start an idle timer.
        if not groups[0] or len(groups[0]) < 1 + writes[0]:
            return False
        steps = phase(groups, writes, width, False)
        return steps is not None and 200 + (steps-1) * (period-1) <= elapsed + 3
    at = groups[boundary]
    for i in range(len(at)):
        if at[i] != 1:
            continue
        before = [*groups[:boundary], at[:i]]
        after = [at[i:], *groups[boundary+1:]]
        pre = phase(before, writes if script else [0], width, False)
        post = phase(after, [0] if script else writes, width, True)
        if pre is None or post is None:
            continue
        ms = (200 + (pre-1)*(period-1) if pre else 0) + (post-1)*(period-1)
        if ms <= elapsed + 3:
            return True
    return False


def terminal_pair(npm, binary, isolated_env, item, raw):
    tty, case = item
    args = shlex.split(case.args)
    script = "exec" in args or "explore" in args
    unicode = "--no-unicode" not in args
    symbols = DOTS if unicode else LINES
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "project-fixture"
        for name, cmd in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                          ("vnpm", [binary])]:
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            start = time.monotonic_ns()
            code, out, err = capture([*cmd, *args], cwd, env, tty)
            elapsed = (time.monotonic_ns() - start) // 1_000_000
            files = snapshot(root)
            opened = "home/opened" in files
            groups, logs = split_frames(err, symbols)
            dest = raw / name
            dest.mkdir()
            (dest / "stdout").write_bytes(out)
            (dest / "stderr").write_bytes(err)
            (dest / "write.json").write_text(json.dumps({
                "args": args, "opened": opened, "exit": code, "elapsed": elapsed, "frames": groups,
            }))
            consumed = "--no-browser" in args and args[-1] != "--no-browser"
            expected = not script and ("--no-browser" not in args or consumed)
            if opened != expected:
                raise AssertionError(("viewer call", dest, args, opened, expected))
            if "--no-progress" in args and not consumed:
                if any(groups) or logs != err:
                    raise AssertionError(("progress when disabled", dest, err))
            elif not timing(groups, script, opened, out, 80 if unicode else 130, len(symbols), elapsed):
                raise AssertionError(("invalid display transition", dest, args, opened, err, groups, elapsed))
            results.append((code, out, logs, files))
            shutil.rmtree(root)
    if results[0] != results[1]:
        raise AssertionError((args, raw, results))


def check_viewer_terminals(npm, binary, isolated_env):
    raw = BIN.parent / "viewer-raw"
    raw.mkdir(exist_ok=True)

    def check(row):
        i, item = row
        terminal_pair(npm, binary, isolated_env, item, Path(tempfile.mkdtemp(dir=raw, prefix=f"{i}-")))

    verify_switches(npm, binary, isolated_env)
    rows = [*viewers(), *manuals()]
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(rows)))
    print(f"Viewer terminals: {len(rows)} CLI cases match (exit, streams, frames, files, viewer calls).")
