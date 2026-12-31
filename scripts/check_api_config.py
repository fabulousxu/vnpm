"""Independent, loopback-only comparisons of the config library exports."""

from check_api_registry import private_api_check
from config_runtime import install
from child_runtime import install as install_child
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
    private_api_check(npm, "config-load", "config-load.jsonl", {"direct": 187 + 16 * 5, "protection": 10})


def check_config_project_api(npm):
    private_api_check(npm, "config-project", "config-project.jsonl", {"direct": 242, "protection": 10})


def check_config_env_api(npm):
    private_api_check(npm, "config-env", "config-env.jsonl", {"direct": 755 + 16 * 14 * 4, "protection": 5})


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


def check_config_catalog_api(npm):
    install_child(npm, BIN.parent)
    private_api_check(npm, "config-catalog", "config-catalog.jsonl", {"direct": 96, "protection": 3})


def check_config_projection_api(npm):
    private_api_check(npm, "config-projection", "config-projection.jsonl", {"direct": 541, "protection": 4})


def check_config_selection_api(npm):
    private_api_check(npm, "config-selection", "config-selection.jsonl", {"direct": 877, "protection": 3})
    private_api_check(npm, "config-selection-live", "config-selection-live.jsonl", {"direct": 528, "protection": 0})


def check_config_agent_api(npm):
    private_api_check(npm, "config-agent", "config-agent.jsonl", {"direct": 618, "protection": 3})


def check_config_errors_api(npm):
    private_api_check(npm, "config-errors", "config-errors.jsonl", {"direct": 116, "protection": 4})


def check_config_integrated_api(npm):
    private_api_check(npm, "config-integrated", "config-integrated.jsonl", {"direct": 55, "protection": 0})
