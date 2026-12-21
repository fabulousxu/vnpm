"""Compare request construction directly at each library's transport boundary."""

import json
import subprocess

from check_api_registry import private_api_check
from reference import ROOT
from test_ports import guard


def check_membership_plan(npm, env):
    source = ROOT / "scripts/js/membership-plan.cjs"
    check = ["node", "--no-global-search-paths", source, npm]
    proc = subprocess.run(guard([], check), cwd=npm, env=env, capture_output=True, timeout=120)
    if proc.returncode or proc.stderr:
        raise AssertionError((proc.returncode, proc.stdout, proc.stderr))
    report = json.loads(proc.stdout)
    if report != {"count": 1705, "errors": 268, "guards": 18}:
        raise AssertionError(report)
    print(f"JS membership request plans: {report}.")


def check_membership_live(npm):
    private_api_check(npm, "membership-live", "membership.jsonl", {"direct": 319, "protection": 28})


def check_api_access(npm):
    private_api_check(npm, "access-live", "access.jsonl",
                      {"direct": 820, "protection": 49, "contrasts": 25})
