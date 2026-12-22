"""Check the JS provider integrity, credential selection and registry options."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from api_runtime import install
from reference import BIN, ROOT, isolated_env
from test_ports import guard


MODULE_TEST = r"""
const { verify, fetch, Parser, Minipass } = require(process.argv[1])
const assert = require('node:assert/strict')
const fs = require('node:fs')
const { join } = require('node:path')
const root = process.argv[2]
assert.equal(typeof fetch, 'function')
assert.equal(typeof Parser, 'function')
assert(Minipass.isStream(new Minipass()))
verify(root)
const file = join(root, 'inventory.json')
assert.throws(() => verify(file), /directory/)
fs.appendFileSync(file, '!')
assert.throws(() => verify(root), /digest/)
fs.symlinkSync('inventory.json', join(root, 'link'))
assert.throws(() => verify(root), /entry/)
"""


def check_api_registry(npm):
    provider = install(npm, BIN.parent)
    with tempfile.TemporaryDirectory(prefix="vnpm-api-options-") as td:
        work = Path(td)
        env = isolated_env(work)
        scratch = work / "copy"
        shutil.copytree(provider, scratch)
        base = ["node", "--no-global-search-paths"]
        probe = [*base, "-e", MODULE_TEST, ROOT / "workspaces/provider.cjs", scratch]
        subprocess.run(guard([], probe), env=env, cwd=work, timeout=30, check=True)
        cmd = [*base, ROOT / "scripts/js/registry-options.cjs", npm]
        proc = subprocess.run(guard([], cmd), env=env, cwd=work, capture_output=True, timeout=90)
        if proc.returncode or proc.stderr:
            raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
        stats = json.loads(proc.stdout)
        if stats != {"count": 526, "refusals": 20, "frames": 535}:
            raise AssertionError(stats)
        print(f"JS registry options: {stats}. Three invalid provider layouts rejected.")


def private_api_check(npm, module, trace, expected, *, fixture=None, synchronize_io=False):
    artifacts = ROOT / ".lake/build/differential"
    artifacts.mkdir(exist_ok=True, parents=True)
    work = Path(tempfile.mkdtemp(prefix=module + "-", dir=artifacts))
    if fixture is not None:
        (work / 'fixture.json').write_text(json.dumps(fixture))
    command = ["bash", ROOT / "scripts/loopback.sh", "node", "--no-global-search-paths",
               ROOT / "scripts/js" / (module + ".cjs"), npm]
    env = isolated_env(work)
    if synchronize_io:
        # Keep callbacks on the JS thread, with a single FIFO-ordered
        # libuv worker for exact observations before and after queued I/O.
        os.mkfifo(work / "work-order", mode=0o600)
        env["UV_THREADPOOL_SIZE"] = "1"
    proc = subprocess.run(command, cwd=work, env=env, capture_output=True, timeout=180)
    (work / "stdout").write_bytes(proc.stdout)
    (work / "stderr").write_bytes(proc.stderr)
    if proc.returncode or proc.stderr or json.loads(proc.stdout) != expected:
        raise AssertionError((work, proc.returncode, proc.stdout, proc.stderr))
    total = 0
    original = 0
    with (work / trace).open() as rows:
        for line in rows:
            record = json.loads(line)
            original += int(record["original"])
            total += 1
    pairs = expected["direct"] + expected.get("contrasts", 0)
    if original != pairs or total != 2 * original + expected["protection"]:
        raise AssertionError((work, total, original))
    print(f"{module}: {expected}. Raw traces in {work}.")


def check_api_http(npm):
    private_api_check(npm, "registry-http", "http-trace.jsonl", {"direct": 140, "protection": 32})


def check_api_stream(npm, env):
    cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/registry-stream.cjs", npm]
    proc = subprocess.run(guard([], cmd), cwd=npm, env=env, timeout=60, capture_output=True)
    if proc.returncode or proc.stderr:
        raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
    report = json.loads(proc.stdout)
    if report != {"tested": 557, "bulk": 16384, "protection": 1}:
        raise AssertionError(report)
    print(f"JS registry stream: {report}.")


def check_api_search(npm):
    private_api_check(npm, "search-live", "search.jsonl", {"direct": 660, "protection": 16})
