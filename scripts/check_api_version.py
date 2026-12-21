"""libnpmversion comparisons against the isolated, pinned JS modules."""

import json
import subprocess

from check_api_registry import private_api_check
from reference import ROOT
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
