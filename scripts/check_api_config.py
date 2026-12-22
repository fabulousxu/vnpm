"""Independent, loopback-only comparisons of the config library exports."""

from check_api_registry import private_api_check
from config_runtime import install
from reference import BIN


def check_config_text_api(npm):
    private_api_check(npm, "config-text", "config-text.jsonl", {"direct": 700, "protection": 10})


def check_config_types_api(npm):
    install(npm, BIN.parent)
    private_api_check(npm, "config-types", "config-types.jsonl", {"direct": 274, "protection": 12})


def check_config_fields_api(npm):
    private_api_check(npm, "config-field", "config-field.jsonl", {"direct": 966, "protection": 17})


def check_config_store_api(npm):
    private_api_check(npm, "config-store", "config-store.jsonl", {"direct": 217, "protection": 4})


def check_config_notice_api(npm):
    private_api_check(npm, "config-notice", "config-notice.jsonl", {"direct": 418, "protection": 10})


def check_config_load_api(npm):
    private_api_check(npm, "config-load", "config-load.jsonl", {"direct": 187, "protection": 10})


def check_config_project_api(npm):
    private_api_check(npm, "config-project", "config-project.jsonl", {"direct": 242, "protection": 10})


def check_config_env_api(npm):
    private_api_check(npm, "config-env", "config-env.jsonl", {"direct": 755, "protection": 5})


def check_config_credential_api(npm):
    private_api_check(npm, "config-credential", "config-credential.jsonl", {"direct": 290, "protection": 7})


def check_config_validate_api(npm):
    private_api_check(npm, "config-validate", "config-validate.jsonl", {"direct": 596, "protection": 7})


def check_config_save_api(npm):
    private_api_check(npm, "config-save", "config-save.jsonl", {"direct": 103, "protection": 20, "contrasts": 2})


def check_config_definition_api(npm):
    private_api_check(npm, "config-definition", "config-definition.jsonl", {"direct": 148, "protection": 8})


def check_config_help_api(npm):
    private_api_check(npm, "config-help", "config-help.jsonl", {"direct": 240, "protection": 3})
