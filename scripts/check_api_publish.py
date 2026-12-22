"""Run the publication library against synthetic loopback registries."""

from check_api_registry import private_api_check


def check_withdraw_api(npm):
    private_api_check(npm, "withdraw", "withdraw.jsonl",
                      {"direct": 376, "protection": 21, "contrasts": 31})
