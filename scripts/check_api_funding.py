"""libnpmfund object graphs, own properties, references and process events."""

import json
import subprocess
from reference import ROOT
from test_ports import guard


def check_api_tree(npm, env):
    entry = ROOT / "scripts/js/funding-tree.cjs"
    cmd = ["node", "--no-global-search-paths", entry, npm]
    proc = subprocess.run(guard([], cmd), cwd=npm, env=env, capture_output=True, timeout=120)
    if proc.returncode or proc.stderr:
        raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
    count = json.loads(proc.stdout)
    if count != 678:
        raise AssertionError(count)
    print(f"JS funding trees: {count} graphs and option combinations match.")
