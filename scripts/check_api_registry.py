"""Check the JS provider integrity, credential selection and registry options."""

import json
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
