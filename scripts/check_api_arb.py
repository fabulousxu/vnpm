"""Private, offline comparisons with the pinned Arborist library."""
import arb_runtime
from check_api_registry import private_api_check
from reference import BIN


def check_arb_canonical_api(npm):
    private_api_check(npm, "arb-canonical", "arb-canonical.jsonl", {"direct": 242, "protection": 6})


def check_arb_selectors_api(npm):
    private_api_check(npm, "arb-selectors", "arb-selectors.jsonl", {"direct": 1460, "protection": 8})


def check_arb_match_api(npm):
    private_api_check(npm, "arb-match", "arb-match.jsonl", {"direct": 944, "protection": 6})


def check_arb_apply_api(npm):
    private_api_check(npm, "arb-apply", "arb-apply.jsonl", {"direct": 366, "protection": 8, "contrasts": 3})


def check_arb_hash_api(npm):
    private_api_check(npm, "arb-hash", "arb-hash.jsonl", {"direct": 207, "protection": 5})


def check_arb_discovery_api(npm):
    private_api_check(npm, "arb-discovery", "arb-discovery.jsonl", {"direct": 640, "protection": 9, "contrasts": 3})


def check_arb_loader_api(npm):
    private_api_check(npm, "arb-loader", "arb-loader.jsonl", {"direct": 21, "protection": 7, "contrasts": 8})


def check_arb_transform_api(npm):
    private_api_check(npm, "arb-transform", "arb-transform.jsonl", {"direct": 456, "protection": 6})


def check_arb_changes_api(npm):
    private_api_check(npm, "arb-changes", "arb-changes.jsonl", {"direct": 224, "protection": 7})


def check_arb_paths_api(npm):
    private_api_check(npm, "arb-paths", "arb-paths.jsonl", {"direct": 1012, "protection": 6})


def check_arb_case_map_api(npm):
    private_api_check(npm, "arb-casemap", "arb-casemap.jsonl", {"direct": 340, "protection": 5})


def check_arb_debug_api(npm):
    private_api_check(npm, "arb-debug", "arb-debug.jsonl", {"direct": 492, "protection": 4})


def check_arb_inventory_api(npm):
    private_api_check(npm, "arb-inventory", "arb-inventory.jsonl", {"direct": 559, "protection": 5})


def check_arb_client_api(npm):
    private_api_check(npm, "arb-client", "arb-client.jsonl", {"direct": 0, "protection": 25})


def check_arb_spec_api(npm):
    arb_runtime.install(npm, BIN.parent)
    private_api_check(npm, "arb-spec", "arb-spec.jsonl", {"direct": 1079, "protection": 8})


def check_arb_lock_spec_api(npm):
    private_api_check(npm, "arb-lock-spec", "arb-lock-spec.jsonl", {"direct": 2575, "protection": 5, "contrasts": 3})


def check_arb_resolution_api(npm):
    private_api_check(npm, "arb-resolution", "arb-resolution.jsonl", {"direct": 1774, "protection": 5, "contrasts": 3})


def check_arb_age_api(npm):
    private_api_check(npm, "arb-age", "arb-age.jsonl", {"direct": 22232, "protection": 9})


def check_arb_validity_api(npm):
    private_api_check(npm, "arb-validity", "arb-validity.jsonl", {"direct": 3718, "protection": 7, "contrasts": 2})


def check_arb_identity_api(npm):
    private_api_check(npm, "arb-identity", "arb-identity.jsonl", {"direct": 3363, "protection": 7, "contrasts": 3})


def check_arb_registry_api(npm):
    private_api_check(npm, "arb-registry", "arb-registry.jsonl", {"direct": 5152, "protection": 7, "contrasts": 7})


def check_arb_patches_api(npm):
    private_api_check(npm, "arb-patches", "arb-patches.jsonl", {"direct": 5220, "protection": 9, "contrasts": 3})


def check_arb_patch_file_api(npm):
    private_api_check(npm, "arb-patch-file", "arb-patch-file.jsonl",
                      {"direct": 3372, "protection": 18, "contrasts": 12}, synchronize_io=True)


def check_arb_nesting_api(npm):
    private_api_check(npm, "arb-nesting", "arb-nesting.jsonl", {"direct": 2648, "protection": 4})


def check_arb_gather_api(npm):
    private_api_check(npm, "arb-gather", "arb-gather.jsonl", {"direct": 4177, "protection": 16})


def check_arb_optional_api(npm):
    private_api_check(npm, "arb-optional", "arb-optional.jsonl", {"direct": 6757, "protection": 4})


def check_arb_peer_sets_api(npm):
    private_api_check(npm, "arb-peer-sets", "arb-peer-sets.jsonl", {"direct": 12428, "protection": 7})


def check_arb_flags_api(npm):
    private_api_check(npm, "arb-flags", "arb-flags.jsonl", {"direct": 9908, "protection": 4})


def check_arb_overrides_api(npm):
    private_api_check(npm, "arb-overrides", "arb-overrides.jsonl", {"direct": 8507, "protection": 9})


def check_arb_edge_api(npm):
    private_api_check(npm, "arb-edge", "arb-edge.jsonl", {"direct": 5096, "protection": 5})


def check_arb_printable_api(npm):
    private_api_check(npm, "arb-printable", "arb-printable.jsonl", {"direct": 2758, "protection": 8})


def check_arb_tree_check_api(npm):
    private_api_check(npm, "arb-tree-check", "arb-tree-check.jsonl", {"direct": 5374, "protection": 4})


def check_arb_yarn_api(npm):
    private_api_check(npm, "arb-yarn", "arb-yarn.jsonl", {"direct": 5645, "protection": 8})


def check_arb_lock_meta_api(npm):
    private_api_check(npm, "arb-lock-meta", "arb-lock-meta.jsonl", {"direct": 5076, "protection": 6})


def check_arb_legacy_lock_api(npm):
    private_api_check(npm, "arb-legacy-lock", "arb-legacy-lock.jsonl", {"direct": 1827, "protection": 5})


def check_arb_lock_document_api(npm):
    private_api_check(npm, "arb-lock-document", "arb-lock-document.jsonl", {"direct": 2369, "protection": 5})


def check_arb_hidden_lock_api(npm):
    private_api_check(npm, "arb-hidden-lock", "arb-hidden-lock.jsonl", {"direct": 168, "protection": 6})
