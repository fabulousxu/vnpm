"""Exercise the libnpmexec adapter only with controlled projects and children."""

from check_api_registry import private_api_check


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
