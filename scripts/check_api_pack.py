"""Pack library stages against the isolated pinned JavaScript library."""

from check_api_registry import private_api_check


def check_pack_source(npm):
    private_api_check(npm, "pack-source", "pack-source.jsonl",
                      {"direct": 707, "failed": 176, "archives": 110, "protection": 8})


def check_pack_store(npm):
    private_api_check(npm, "pack-store", "store.jsonl",
                      {"direct": 125, "failed": 63, "cross": 40, "protection": 26})
