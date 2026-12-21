"""Run an unchanged Arborist command and the Lean driver at the same path."""

from base64 import b64encode
from dataclasses import dataclass
from decimal import Decimal
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import fixture, snapshot
from reference import BIN, isolated_env
from test_ports import guard


@dataclass(frozen=True)
class Run:
    status: int
    out: bytes
    err: bytes
    files: dict
    pid: int
    wall: int
    root: Path
    start: int
    end: int

    def archive(self, base):
        base.mkdir(parents=True, exist_ok=True)
        (base / "stdout").write_bytes(self.out)
        (base / "stderr").write_bytes(self.err)
        (base / "raw.json").write_text(json.dumps({
            "exit": self.status, "root": str(self.root), "pid": self.pid, "wall": self.wall,
            "start": self.start, "end": self.end, "files": self.files,
        }, default=lambda b: b64encode(b).decode()))


def run(case, root, cli, ports=(), setup=None):
    root.mkdir()
    cwd, env = fixture(case, root, isolated_env)
    if setup:
        setup(root)
    args = shlex.split(case.args) if isinstance(case.args, str) else case.args
    command = [*cli, *[arg.replace("{BASE}", str(root)) for arg in args]]
    start = time.time_ns()
    before = time.monotonic_ns()
    with subprocess.Popen(guard(ports, command), cwd=cwd, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, stdin=subprocess.DEVNULL) as p:
        try:
            out, err = p.communicate(timeout=40)
        except subprocess.TimeoutExpired:
            p.kill()
            p.communicate()
            raise
        elapsed = time.monotonic_ns() - before
    end = time.time_ns()
    result = Run(p.returncode, out, err, snapshot(root), p.pid, elapsed, root, start, end)
    shutil.rmtree(root)
    return result


def pair(npm, case, dest, script=None):
    arb = npm / "workspaces/arborist/bin/index.js"
    js = ["node", "--no-global-search-paths", *(script or [arb])]
    with tempfile.TemporaryDirectory(prefix="arb-", dir=npm.parent) as td:
        # A workspace relative "file:../../../name" in the reference may
        # climb three levels from project. Keep every ancestor in the fixture.
        base = Path(td) / "outer" / "inner" / "fixture"
        base.parent.mkdir(parents=True)
        a = run(case, base, js)
        a.archive(dest / "js")
        b = run(case, base, [BIN / "vnpm-arborist"])
        b.archive(dest / "lean")
        (dest / "case.txt").write_text(repr(case))
        return a, b


PID = re.compile(rb"(?m)^(\d+) (?=(?:\x1b\[35m)?(?:silly|verbose|info|http|notice|warn|error)\b)")
NUMBER = rb"(\d+(?:\.\d+)?(?:e[+-]?\d+)?)"
SPAN = re.compile(rb"(?m)^<pid> (?:\x1b\[35m)?info(?:\x1b\[39m)? timeEnd (?:\x1b\[2m)?"
                  rb"([^ \n]+) " + NUMBER + rb"s(?:\x1b\[22m)?$")
SUMMARY = re.compile(rb"(?m)^(?:<pid> (?:\x1b\[35m)?info(?:\x1b\[39m)? )?read \d+ deps in " + NUMBER + rb"ms$")


RESOLVED = re.compile(rb"(?m)^(?:<pid> (?:\x1b\[35m)?info(?:\x1b\[39m)? )?(?:resolved \d+ deps|done) in " + NUMBER + rb"s$")


class Measured:
    """Only substitute a PID observed at exec and durations validated in ns."""

    def __init__(self, result):
        self.result = result
        self.times = {}

    def check(self, label, value, scale):
        n = Decimal(value.decode("ascii")) * scale
        if n != int(n) or not 0 <= n <= self.result.wall:
            raise AssertionError((label, n, self.result.wall))
        if self.times.setdefault(label, int(n)) != int(n):
            raise AssertionError(("inconsistent duration", label, n, self.times))

    def stream(self, data):
        def pid(m):
            if m[1] != str(self.result.pid).encode():
                raise AssertionError((self.result.pid, m[1]))
            return b"<pid> "

        def span(m):
            self.check(m[1], m[2], 10**9)
            return m[0][:m.start(2)-m.start()] + b"<time>" + m[0][m.end(2)-m.start():]

        def summary(m):
            self.check(b"summary", m[1], 10**6)
            return m[0][:m.start(1)-m.start()] + b"<time>ms"

        def resolved(m):
            self.check(b"summary", m[1], 10**9)
            return m[0][:m.start(1)-m.start()] + b"<time>s"

        return RESOLVED.sub(resolved, SUMMARY.sub(summary, SPAN.sub(span, PID.sub(pid, data))))

    def validate(self):
        for key, elapsed in self.times.items():
            if key.startswith(b"bin:") and key.endswith(b":script"):
                if self.times.get(b"summary", elapsed) != elapsed:
                    raise AssertionError(("script/summary", self.times))
                if self.times.get(b"arborist:ctor", 0) > elapsed:
                    raise AssertionError(("ctor/script", self.times))
                if elapsed > self.times.get(key[:-6]+b"init", self.result.wall):
                    raise AssertionError(("script/init", self.times))

    def normalize(self, logs=()):
        out = self.stream(self.result.out)
        err = self.stream(self.result.err)
        files = self.result.files.copy()
        for key in logs:
            tag, mode, data = files[key]
            files[key] = (tag, mode, self.stream(data))
        self.validate()
        return self.result.status, out, err, files


def compare(expected, actual):
    problems = []
    for name, a, b in zip(("exit", "stdout", "stderr"), expected[:3], actual[:3], strict=True):
        if a != b:
            problems.append((name, a, b))
    for key in sorted(expected[3].keys() | actual[3].keys()):
        a, b = expected[3].get(key), actual[3].get(key)
        if a != b:
            problems.append((key, a, b))
    return problems
