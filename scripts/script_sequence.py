"""Consecutive offline CLI runs, comparing every step including cache history."""

from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import fixture, snapshot
from check_fetch import normalize_cache
from reference import BIN
from test_ports import guard


def observe(npm, binary, isolated_env, title, initial, steps):
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        for label, cmd in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]), ("vnpm", [binary])]:
            root.mkdir()
            cwd, env = fixture(initial, root, isolated_env)
            rows = set()
            observations = []
            for i, step in enumerate(steps):
                command, action = step if isinstance(step, tuple) else (step, None)
                if action:
                    action(cwd)
                start = time.time_ns() // 1_000_000
                args = [*cmd, *shlex.split(command), "--json", "--no-audit"]
                r = subprocess.run(guard([], args), cwd=cwd, env=env, capture_output=True, timeout=40)
                end = time.time_ns() // 1_000_000
                raw = BIN.parent / "script-sequence-raw" / f"{title}-{i}-{label}"
                state = normalize_cache(snapshot(root), raw, start, end, known=rows, pacote=True)
                observations.append((r.returncode, r.stdout, r.stderr, state))
            results.append(observations)
            shutil.rmtree(root)
    return results


def sequence(npm, binary, isolated_env, title, initial, steps):
    results = observe(npm, binary, isolated_env, title, initial, steps)
    for i, (a, b) in enumerate(zip(*results, strict=True)):
        if a != b or a[0]:
            raise AssertionError((title, i, steps[i], a, b))
    return results[1]
