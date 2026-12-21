"""libnpmversion comparisons against the isolated, pinned JS modules."""

import json
import subprocess
import tempfile
from pathlib import Path

from check_api_registry import private_api_check
from child_runtime import install
from reference import ROOT, BIN, isolated_env
from test_ports import guard


def check_api_version(npm, env):
    cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/version-plan.cjs", npm]
    proc = subprocess.run(guard([], cmd), cwd=npm, env=env, timeout=60, capture_output=True)
    if proc.returncode or proc.stderr:
        raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
    report = json.loads(proc.stdout)
    if report != {"total": 735, "success": 351, "errors": 384}:
        raise AssertionError(report)
    print(f"Version plan: {report}.")


def check_api_documents(npm):
    private_api_check(npm, "version-documents", "documents.jsonl",
                      {"direct": 383, "failed": 80, "contrasts": 5, "protection": 5})


def check_version_live(npm):
    private_api_check(npm, "version-live", "calls.jsonl",
                      {"direct": 212, "failed": 82, "contrasts": 4, "protection": 0})


def check_hook_env(npm):
    install(npm, BIN.parent)
    with tempfile.TemporaryDirectory(prefix="vnpm-api-child-") as td:
        work = Path(td)
        cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/hook-env.cjs", npm]
        proc = subprocess.run(guard([], cmd), cwd=work, env=isolated_env(work), timeout=60, capture_output=True)
        if proc.returncode or proc.stderr:
            raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
        report = json.loads(proc.stdout)
        if report != {"checked": 408, "frames": 418, "invalidTrees": 3}:
            raise AssertionError(report)
        print(f"API package environment: {report}.")
