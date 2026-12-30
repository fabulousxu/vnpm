"""libnpmexec cache identity and the distinct order of _npx.packages."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import fixture, snapshot, worker_count
from check_exec import pair, xcase
from reference import reference_command
from test_ports import guard


NAMES = [
    ("z", "ä"), ("à", "z"), ("b", "é", "z"), ("A", "a", "_"), ("a2", "a10", "a1"),
    ("a😀", "az"), ("中文", "é"), ("a", "é", "e\u0301"), ("a b", "a-é", "a-1"),
    ("a+", "a%20x", "a1"), ("Å", "Z", "乂"), ("д", "京"), ("z", "ä", "z"),
]


def command(names, npx, yes):
    args = ([] if npx else ["exec"]) + ["--yes" if yes else "--no"]
    args += ["--package=./" + name for name in names]
    return [*args, "--ignore-scripts", "--offline", "--no-fund", "--no-audit", "-c", "echo ok"]


def case(names, npx, yes):
    packages = {name: {"name": f"pkg-{i}", "version": "1.0.0"} for i, name in enumerate(names)}
    return xcase(command(names, npx, yes), packages=packages, bins={})


def reuse(npm, binary, isolated_env, names, npx):
    """Exercise both writer orders at one path, comparing each step with npm alone."""
    paths = (names, tuple(reversed(names)), names)
    entry = "npx-cli.js" if npx else "npm-cli.js"
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td) / "fixture"
        reference = None
        for which in [(False, False, False), (False, True, False), (True, False, True)]:
            root.mkdir()
            cwd, env = fixture(case(names, npx, True), root, isolated_env)
            steps = []
            for candidate, order in zip(which, paths, strict=True):
                args = command(order, npx, True)
                exe = [binary] if candidate else reference_command(npm, args, entry)
                proc = subprocess.run(guard([], [*exe, *args]), cwd=cwd, env=env,
                                      stdin=subprocess.DEVNULL, capture_output=True, timeout=40)
                records = list((root/"cache"/"_npx").glob("*/package.json"))
                if proc.returncode or proc.stdout != b"ok\n" or len(records) != 1:
                    raise AssertionError((names, npx, which, order, proc, records))
                saved = json.loads(records[0].read_bytes())["_npx"]["packages"]
                if saved != [str(cwd / name) for name in order]:
                    raise AssertionError((names, npx, which, order, saved))
                steps.append((proc.returncode, proc.stdout, proc.stderr, snapshot(root)))
            if reference is None:
                reference = steps
            elif reference != steps:
                raise AssertionError((names, npx, which, reference, steps))
            shutil.rmtree(root)


def check_exec_order(npm, binary, isolated_env):
    def program(npx):
        return npm / "bin/vnpx" if npx else binary

    def direct(item):
        i, (names, npx, yes) = item
        a, b = pair(npm, program(npx), isolated_env, case(names, npx, yes), f"order-{i}")
        if a != b:
            raise AssertionError((names, npx, yes, a, b))

    def mixed(item):
        names, npx = item
        reuse(npm, program(npx), isolated_env, names, npx)

    direct_cases = list(product(NAMES, (False, True), (True, False)))
    mixed_cases = list(product([("z", "ä"), ("b", "é", "z"), ("a😀", "az"),
                                ("中文", "é"), ("a b", "a-é", "a-1"), ("z", "ä", "z")], (False, True)))
    with ThreadPoolExecutor(worker_count()) as pool:
        list(pool.map(direct, enumerate(direct_cases)))
        list(pool.map(mixed, mixed_cases))
    print(f"Exec order: {len(direct_cases)} CLI pairs and {2 * len(mixed_cases)} "
          "three-call cache reuse sequences agree.")
