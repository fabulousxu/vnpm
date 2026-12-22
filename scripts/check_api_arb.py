"""Private, offline comparisons with the pinned Arborist library."""
from check_api_registry import private_api_check


def check_arb_canonical_api(npm):
    private_api_check(npm, "arb-canonical", "arb-canonical.jsonl", {"direct": 242, "protection": 6})


def check_arb_selectors_api(npm):
    private_api_check(npm, "arb-selectors", "arb-selectors.jsonl", {"direct": 1460, "protection": 8})
