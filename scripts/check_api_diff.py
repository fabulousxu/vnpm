"""Run the pinned libnpmdiff modules in a private network namespace."""

from check_api_registry import private_api_check
from check_diff import patch_cases


def check_diff_format_api(npm):
    private_api_check(npm, "diff-format", "format.jsonl",
                      {"direct": 3431, "paths": 1338, "formats": 2066, "failed": 6, "protection": 11},
                      fixture=list(patch_cases()))
