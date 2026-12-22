"""Exercise the libnpmexec adapter only with controlled projects and children."""

from check_api_registry import private_api_check
from exec_runtime import install
from reference import BIN


def check_exec_lookup_api(npm):
    private_api_check(npm, "exec-lookup", "exec-lookup.jsonl",
                      {"direct": 627, "protection": 9, "contrasts": 10})


def check_exec_review_api(npm):
    private_api_check(npm, "exec-review", "exec-review.jsonl",
                      {"direct": 657, "protection": 8, "contrasts": 11})


def check_exec_run_api(npm):
    private_api_check(npm, "exec-run", "exec-run.jsonl",
                      {"direct": 564, "protection": 10})


def check_exec_live_api(npm):
    private_api_check(npm, "exec-live", "exec-live.jsonl",
                      {"direct": 127, "protection": 178, "contrasts": 3})


def check_exec_lock_api(npm):
    install(npm, BIN.parent)
    private_api_check(npm, "exec-lock", "exec-lock.jsonl",
                      {"direct": 28, "protection": 82, "contrasts": 6})


def check_exec_actual_api(npm):
    private_api_check(npm, "exec-actual", "exec-actual.jsonl",
                      {"direct": 210, "protection": 9, "entries": 180, "failed": 18})


def check_exec_discover_api(npm):
    private_api_check(npm, "exec-discover", "exec-discover.jsonl",
                      {"direct": 446, "protection": 10, "contrasts": 6})


def check_exec_cache_api(npm):
    private_api_check(npm, "exec-cache", "exec-cache.jsonl",
                      {"direct": 126, "protection": 18, "contrasts": 6})


def check_exec_manifest_api(npm):
    private_api_check(npm, "exec-manifest", "exec-manifest.jsonl",
                      {"direct": 157, "failed": 57, "protection": 4, "contrasts": 21})


def check_exec_channel_api(npm):
    private_api_check(npm, "exec-channel", "exec-channel.jsonl", {"direct": 0, "protection": 34})


def check_exec_solve_api(npm):
    private_api_check(npm, "exec-solve", "exec-solve.jsonl",
                      {"direct": 91, "failed": 8, "entries": 175, "protection": 12})


def check_exec_reify_api(npm):
    private_api_check(npm, "exec-reify", "exec-reify.jsonl",
                      {"direct": 132, "failed": 9, "entries": 250, "protection": 15, "contrasts": 1})


def check_exec_calls_api(npm):
    private_api_check(npm, "exec-calls", "exec-calls.jsonl", {"direct": 0, "protection": 26})


def check_exec_entry_api(npm):
    private_api_check(npm, "exec-entry", "exec-entry.jsonl",
                      {"direct": 62, "failed": 10, "protection": 4})


def check_exec_pure_api(npm):
    private_api_check(npm, "exec-pure", "exec-pure.jsonl", {"direct": 0, "protection": 103})
