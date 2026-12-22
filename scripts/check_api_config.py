"""Independent, loopback-only comparisons of the config library exports."""

from check_api_registry import private_api_check


def check_config_text_api(npm):
    private_api_check(npm, "config-text", "config-text.jsonl", {"direct": 700, "protection": 10})
