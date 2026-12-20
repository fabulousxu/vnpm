"""Raw process comparisons in two consecutive copies at one isolated path."""

from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_fetch import normalize_cache
from reference import BIN, reference_command

from check_cli import fixture, snapshot
from test_ports import guard


def pair(npm, binary, isolated_env, case, index, *, entry="npm-cli.js", stdin=None, cache_label=None,
         default_engine=False):
    args = shlex.split(case.args) if isinstance(case.args,str) else case.args
    results = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        for exe in [reference_command(npm,args,entry,default_engine=default_engine),[binary]]:
            root.mkdir()
            cwd,env = fixture(case,root,isolated_env)
            start = time.time_ns() // 1_000_000
            proc = subprocess.run(guard([], [*exe,*args]), cwd=cwd, env=env, stdin=stdin, capture_output=True, timeout=40)
            end = time.time_ns() // 1_000_000
            after = snapshot(root)
            if cache_label and any("/_cacache/index-v5/" in k for k in after):
                label = "npm" if not results else "vnpm"
                after = normalize_cache(after, BIN.parent / cache_label / f"{index}-{label}", start, end, pacote=True)
            results.append((proc.returncode,proc.stdout,proc.stderr,after))
            shutil.rmtree(root)
    return results
