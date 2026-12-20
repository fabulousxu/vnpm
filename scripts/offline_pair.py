"""Raw process comparisons in two consecutive copies at one isolated path."""

from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import fixture, snapshot
from test_ports import guard


def pair(npm, binary, isolated_env, case, index):
    args = shlex.split(case.args) if isinstance(case.args,str) else case.args
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        for exe in [["node","--no-global-search-paths",npm/"bin/npm-cli.js"],[binary]]:
            root.mkdir()
            cwd,env = fixture(case,root,isolated_env)
            proc = subprocess.run(guard([], [*exe,*args]), cwd=cwd, env=env, capture_output=True, timeout=40)
            results.append((proc.returncode,proc.stdout,proc.stderr,snapshot(root)))
            shutil.rmtree(root)
    return results
