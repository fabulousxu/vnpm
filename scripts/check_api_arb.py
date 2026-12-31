"""Private, offline comparisons with the pinned Arborist library."""
import json
from pathlib import Path
import tempfile

import arb_runtime
from check_cli import snapshot
from check_hidden import hidden_cases
from check_lock import lock_cases, legacy_cases, options
from check_lock_save import save_case_groups
from check_lock_tree import cases as lock_graphs
from lock_fixtures import export_locks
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
    private_api_check(npm, "arb-overrides", "arb-overrides.jsonl", {"direct": 8791, "protection": 9})
    private_api_check(npm, "arb-override-select", "arb-override-select.jsonl",
                      {"direct": 720, "protection": 1})


def check_arb_edge_api(npm):
    private_api_check(npm, "arb-edge", "arb-edge.jsonl", {"direct": 5096, "protection": 5})
    private_api_check(npm, "arb-edge-spec", "arb-edge-spec.jsonl", {"direct": 484, "protection": 0})


def check_arb_printable_api(npm):
    private_api_check(npm, "arb-printable", "arb-printable.jsonl", {"direct": 2758, "protection": 8})


def check_arb_tree_check_api(npm):
    private_api_check(npm, "arb-tree-check", "arb-tree-check.jsonl", {"direct": 5374, "protection": 4})


def check_arb_yarn_api(npm):
    private_api_check(npm, "arb-yarn", "arb-yarn.jsonl", {"direct": 5645 + 128 + 7 + 32 + 5, "protection": 8})


def check_arb_lock_meta_api(npm):
    private_api_check(npm, "arb-lock-meta", "arb-lock-meta.jsonl", {"direct": 5076, "protection": 6})


def check_arb_legacy_lock_api(npm):
    private_api_check(npm, "arb-legacy-lock", "arb-legacy-lock.jsonl", {"direct": 1827, "protection": 5})


def check_arb_lock_document_api(npm):
    private_api_check(npm, "arb-lock-document", "arb-lock-document.jsonl", {"direct": 2369, "protection": 5})


def check_arb_hidden_lock_api(npm):
    private_api_check(npm, "arb-hidden-lock", "arb-hidden-lock.jsonl", {"direct": 168, "protection": 6})


def lock_samples(root):
    def entries(folder, make):
        folder.mkdir()
        return [json.loads(case) for case in make(folder)]

    cases = entries(root / "ordinary", lock_cases) + entries(root / "legacy", legacy_cases)
    fixtures = export_locks(root)
    cases += [json.loads(options(path.parent)) for path in sorted(fixtures.rglob("package-lock.json"))]
    cases += entries(root / "hidden", hidden_cases)
    if len(cases) != 550:
        raise AssertionError("expected all 477 lock and 73 hidden examples")
    return cases


def check_arb_lock_load_api(npm):
    with tempfile.TemporaryDirectory(prefix="lock-api-", dir=npm.parent) as temp:
        root = Path(temp)
        cases = lock_samples(root)
        before = snapshot(root)
        private_api_check(npm, "arb-lock-load", "arb-lock-load.jsonl",
                          {"direct": 3502, "protection": 7}, fixture=cases)
        if snapshot(root) != before:
            raise AssertionError("Shrinkwrap altered a load fixture")


def check_arb_lock_edge_api(npm):
    private_api_check(npm, "arb-lock-edge", "arb-lock-edge.jsonl", {"direct": 3906, "protection": 5})


def check_arb_lock_format_api(npm):
    private_api_check(npm, "arb-lock-format", "arb-lock-format.jsonl", {"direct": 1340, "protection": 5})


def check_arb_legacy_write_api(npm):
    private_api_check(npm, "arb-legacy-write", "arb-legacy-write.jsonl", {"direct": 1360, "protection": 5})


def commit_samples(root):
    graphs = list(lock_graphs())
    if len(graphs) != 1110:
        raise AssertionError("unexpected graph inventory")
    return {"locks": lock_samples(root), "graphs": graphs}


def check_arb_lock_commit_api(npm):
    with tempfile.TemporaryDirectory(prefix="lock-api-", dir=npm.parent) as temp:
        root = Path(temp)
        cases = commit_samples(root)
        before = snapshot(root)
        private_api_check(npm, "arb-lock-commit", "arb-lock-commit.jsonl",
                          {"direct": 2711, "protection": 5}, fixture=cases)
        if snapshot(root) != before:
            raise AssertionError("Shrinkwrap altered a load fixture")


def save_samples(root):
    standard, ordered = save_case_groups(root)
    cases = [json.loads(line) for line in standard]
    fixtures = export_locks(root)
    cases.extend(dict(path=str(file.parent)) for file in sorted(fixtures.rglob("package-lock.json")))
    if len(cases) != 181:
        raise AssertionError("incomplete save inventory")
    return cases, [json.loads(line) for line in ordered]


def check_arb_lock_save_api(npm):
    with tempfile.TemporaryDirectory(prefix="lock-api-", dir=npm.parent) as temp:
        root = Path(temp)
        cases, ordered = save_samples(root)
        before = snapshot(root)
        private_api_check(npm, "arb-lock-save", "arb-lock-save.jsonl",
                          {"direct": 187, "protection": 9}, fixture=cases)
        if snapshot(root) != before:
            raise AssertionError("Shrinkwrap altered the immutable save inputs")
        # Run all 72 ordering inputs in addition to the original 181. Both
        # passes exercise the six extra save paths and nine refusal cases.
        private_api_check(npm, "arb-lock-save", "arb-lock-save.jsonl",
                          {"direct": 78, "protection": 9}, fixture=ordered)
        if snapshot(root) != before:
            raise AssertionError("Shrinkwrap altered the immutable save inputs")


def check_arb_dependencies_api(npm):
    private_api_check(npm, "arb-dependencies", "arb-dependencies.jsonl", {"direct": 2698, "protection": 6})


def check_arb_node_flags_api(npm):
    private_api_check(npm, "arb-node-flags", "arb-node-flags.jsonl", {"direct": 2170, "protection": 5})


def check_arb_node_info_api(npm):
    private_api_check(npm, "arb-node-info", "arb-node-info.jsonl", {"direct": 4353, "protection": 5})


def check_arb_node_bundle_api(npm):
    private_api_check(npm, "arb-node-bundle", "arb-node-bundle.jsonl", {"direct": 13824, "protection": 5})


def check_arb_node_explain_api(npm):
    private_api_check(npm, "arb-node-explain", "arb-node-explain.jsonl", {"direct": 8192, "protection": 5})


def check_arb_node_bins_api(npm):
    private_api_check(npm, "arb-node-bins", "arb-node-bins.jsonl", {"direct": 4689, "protection": 7})


def check_arb_node_overrides_api(npm):
    private_api_check(npm, "arb-node-overrides", "arb-node-overrides.jsonl", {"direct": 8168, "protection": 5})


def check_arb_node_deps_api(npm):
    private_api_check(npm, "arb-node-deps", "arb-node-deps.jsonl", {"direct": 6155, "protection": 5})


def check_arb_node_relations_api(npm):
    private_api_check(npm, "arb-node-relations", "arb-node-relations.jsonl", {"direct": 9048, "protection": 6})


def check_arb_node_data_api(npm):
    private_api_check(npm, "arb-node-data", "arb-node-data.jsonl", {"direct": 11780, "protection": 5})


def check_arb_node_move_api(npm):
    private_api_check(npm, "arb-node-move", "arb-node-move.jsonl", {"direct": 4869, "protection": 6})


def check_arb_node_root_api(npm):
    private_api_check(npm, "arb-node-root", "arb-node-root.jsonl", {"direct": 639, "protection": 5})


def check_arb_link_api(npm):
    private_api_check(npm, "arb-link", "arb-link.jsonl", {"direct": 2704, "protection": 5})


def check_arb_query_plan_api(npm):
    private_api_check(npm, "arb-query-plan", "arb-query-plan.jsonl", {"direct": 8832, "protection": 5})
    private_api_check(npm, "arb-query-fields", "arb-query-fields.jsonl", {"direct": 225, "protection": 0})


def check_arb_query_match_api(npm):
    private_api_check(npm, "arb-query-match", "arb-query-match.jsonl", {"direct": 7186, "protection": 7})


def check_arb_query_updates_api(npm):
    private_api_check(npm, "arb-query-updates", "arb-query-updates.jsonl", {"direct": 2520, "protection": 6})


def check_arb_query_notices_api(npm):
    private_api_check(npm, "arb-query-notices", "arb-query-notices.jsonl", {"direct": 2024, "protection": 6})


def check_arb_query_api(npm):
    private_api_check(npm, "arb-query", "arb-query.jsonl", {"direct": 216, "protection": 0})


def check_arb_tracker_api(npm):
    private_api_check(npm, "arb-tracker", "arb-tracker.jsonl", {"direct": 4650, "protection": 8})


def check_arb_realpath_api(npm):
    private_api_check(npm, "arb-realpath", "arb-realpath.jsonl", {"direct": 1333, "protection": 6})


def check_arb_isolated_api(npm):
    private_api_check(npm, "arb-isolated", "arb-isolated.jsonl", {"direct": 4223, "protection": 5})


def check_arb_diff_action_api(npm):
    private_api_check(npm, "arb-diff-action", "arb-diff-action.jsonl", {"direct": 14557, "protection": 5})


def check_arb_diff_scope_api(npm):
    private_api_check(npm, "arb-diff-scope", "arb-diff-scope.jsonl", {"direct": 10240, "protection": 5})


def check_arb_diff_tree_api(npm):
    private_api_check(npm, "arb-diff-tree", "arb-diff-tree.jsonl", {"direct": 16527, "protection": 7})


def check_arb_placement_api(npm):
    private_api_check(npm, "arb-placement", "arb-placement.jsonl", {"direct": 38116, "protection": 6})


def check_arb_place_conflict_api(npm):
    private_api_check(npm, "arb-place-conflict", "arb-place-conflict.jsonl", {"direct": 6656, "protection": 5})


def check_arb_place_prune_api(npm):
    private_api_check(npm, "arb-place-prune", "arb-place-prune.jsonl", {"direct": 4608, "protection": 5})


def check_arb_place_api(npm):
    private_api_check(npm, "arb-place", "arb-place.jsonl", {"direct": 4614, "protection": 5})


def check_arb_signals_api(npm):
    private_api_check(npm, "arb-signals", "arb-signals.jsonl", {"direct": 1162, "protection": 8})


def check_arb_packument_cache_api(npm):
    private_api_check(npm, "arb-packument-cache", "arb-packument-cache.jsonl", {"direct": 3992, "protection": 11})


def check_arb_install_scripts_api(npm):
    private_api_check(npm, "arb-install-scripts", "arb-install-scripts.jsonl", {"direct": 8454, "protection": 7})


def check_arb_script_identity_api(npm):
    private_api_check(npm, "arb-script-identity", "arb-script-identity.jsonl", {"direct": 8168, "protection": 7})


def check_arb_script_policy_api(npm):
    private_api_check(npm, "arb-script-policy", "arb-script-policy.jsonl", {"direct": 5724, "protection": 10})


def check_arb_review_api(npm):
    private_api_check(npm, "arb-review", "arb-review.jsonl", {"direct": 6410, "protection": 8})


def check_arb_constructor_api(npm):
    private_api_check(npm, "arb-constructor", "arb-constructor.jsonl", {"direct": 4383, "protection": 6})


def check_arb_workspace_set_api(npm):
    private_api_check(npm, "arb-workspace-set", "arb-workspace-set.jsonl", {"direct": 4104, "protection": 13})


def check_arb_workspace_map_api(npm):
    private_api_check(npm, "arb-workspace-map", "arb-workspace-map.jsonl", {"direct": 4158, "protection": 9})


def check_arb_manifest_api(npm):
    private_api_check(npm, "arb-manifest", "arb-manifest.jsonl", {"direct": 4126, "protection": 8})


def check_arb_workspace_disk_api(npm):
    private_api_check(npm, "arb-workspace-disk", "arb-workspace-disk.jsonl", {"direct": 801, "protection": 8})


def check_arb_virtual_edges_api(npm):
    private_api_check(npm, "arb-virtual-edges", "arb-virtual-edges.jsonl", {"direct": 4114, "protection": 6})


def check_arb_virtual_api(npm):
    private_api_check(npm, "arb-virtual", "arb-virtual.jsonl", {"direct": 225, "protection": 10})


def check_arb_actual_paths_api(npm):
    private_api_check(npm, "arb-actual-paths", "arb-actual-paths.jsonl", {"direct": 8389, "protection": 8})


def check_arb_actual_api(npm):
    private_api_check(npm, "arb-actual", "arb-actual.jsonl", {"direct": 155, "protection": 9})


def check_arb_install_checks_api(npm):
    private_api_check(npm, "arb-install-checks", "arb-install-checks.jsonl", {"direct": 8627, "protection": 10})


def check_arb_ideal_settings_api(npm):
    private_api_check(npm, "arb-ideal-settings", "arb-ideal-settings.jsonl", {"direct": 2248, "protection": 11})


def check_arb_ideal_checks_api(npm):
    private_api_check(npm, "arb-ideal-checks", "arb-ideal-checks.jsonl", {"direct": 4116, "protection": 6})


def check_arb_ideal_finish_api(npm):
    private_api_check(npm, "arb-ideal-finish", "arb-ideal-finish.jsonl", {"direct": 117, "protection": 9})


def check_arb_ideal_extensions_api(npm):
    private_api_check(npm, "arb-ideal-extensions", "arb-ideal-extensions.jsonl", {"direct": 128, "protection": 6})


def check_arb_ideal_queue_api(npm):
    private_api_check(npm, "arb-ideal-queue", "arb-ideal-queue.jsonl", {"direct": 1024, "protection": 6})


def check_arb_ideal_init_api(npm):
    private_api_check(npm, "arb-ideal-init", "arb-ideal-init.jsonl", {"direct": 164, "protection": 6})


def check_arb_ideal_flags_api(npm):
    private_api_check(npm, "arb-ideal-flags", "arb-ideal-flags.jsonl", {"direct": 812, "protection": 10})


def check_arb_ideal_problems_api(npm):
    private_api_check(npm, "arb-ideal-problems", "arb-ideal-problems.jsonl", {"direct": 768, "protection": 6})


def check_arb_ideal_updates_api(npm):
    private_api_check(npm, "arb-ideal-updates", "arb-ideal-updates.jsonl", {"direct": 454, "protection": 7})


def check_arb_ideal_add_api(npm):
    private_api_check(npm, "arb-ideal-add", "arb-ideal-add.jsonl", {"direct": 384, "protection": 7})


def check_arb_ideal_report_api(npm):
    private_api_check(npm, "arb-ideal-report", "arb-ideal-report.jsonl", {"direct": 258, "protection": 7})


def check_arb_ideal_requests_api(npm):
    private_api_check(npm, "arb-ideal-requests", "arb-ideal-requests.jsonl", {"direct": 448, "protection": 6})


def check_arb_ideal_tasks_api(npm):
    private_api_check(npm, "arb-ideal-tasks", "arb-ideal-tasks.jsonl", {"direct": 1515, "protection": 9})


def check_arb_ideal_inflate_api(npm):
    private_api_check(npm, "arb-ideal-inflate", "arb-ideal-inflate.jsonl", {"direct": 768, "protection": 8})


def check_arb_ideal_manifest_api(npm):
    private_api_check(npm, "arb-ideal-manifest", "arb-ideal-manifest.jsonl", {"direct": 1024, "protection": 8})


def check_arb_ideal_candidate_api(npm):
    private_api_check(npm, "arb-ideal-candidate", "arb-ideal-candidate.jsonl", {"direct": 512, "protection": 7})


def check_arb_ideal_edge_api(npm):
    private_api_check(npm, "arb-ideal-edge", "arb-ideal-edge.jsonl", {"direct": 512, "protection": 7})


def check_arb_ideal_peers_api(npm):
    private_api_check(npm, "arb-ideal-peers", "arb-ideal-peers.jsonl", {"direct": 768, "protection": 8})


def check_arb_ideal_placement_api(npm):
    private_api_check(npm, "arb-ideal-placement", "arb-ideal-placement.jsonl", {"direct": 512, "protection": 7})


def check_arb_ideal_links_api(npm):
    private_api_check(npm, "arb-ideal-links", "arb-ideal-links.jsonl", {"direct": 512, "protection": 7})


def check_arb_ideal_build_api(npm):
    private_api_check(npm, "arb-ideal-build", "arb-ideal-build.jsonl", {"direct": 512, "protection": 7})


def check_arb_ideal_fetch_api(npm):
    private_api_check(npm, "arb-ideal-fetch", "arb-ideal-fetch.jsonl", {"direct": 114, "protection": 9})


def check_arb_ideal_extract_api(npm):
    private_api_check(npm, "arb-ideal-extract", "arb-ideal-extract.jsonl", {"direct": 83, "protection": 16})


def check_arb_ideal_entry_api(npm):
    private_api_check(npm, "arb-ideal-entry", "arb-ideal-entry.jsonl", {"direct": 288, "protection": 6})


def check_arb_rebuild_scope_api(npm):
    private_api_check(npm, "arb-rebuild-scope", "arb-rebuild-scope.jsonl", {"direct": 523, "protection": 6})


def check_arb_rebuild_set_api(npm):
    private_api_check(npm, "arb-rebuild-set", "arb-rebuild-set.jsonl", {"direct": 1310, "protection": 6})


def check_arb_rebuild_queue_api(npm):
    private_api_check(npm, "arb-rebuild-queue", "arb-rebuild-queue.jsonl", {"direct": 6504, "protection": 8})


def check_arb_bin_check_api(npm):
    private_api_check(npm, "arb-bin-check", "arb-bin-check.jsonl", {"direct": 2432, "protection": 7})


def check_arb_bin_file_api(npm):
    private_api_check(npm, "arb-bin-file", "arb-bin-file.jsonl", {"direct": 210, "protection": 17})


def check_arb_bin_links_api(npm):
    private_api_check(npm, "arb-bin-links", "arb-bin-links.jsonl", {"direct": 984, "protection": 5})


def check_arb_reify_failure_api(npm):
    private_api_check(npm, "arb-reify-failure", "arb-reify-failure.jsonl", {"direct": 2608, "protection": 6})


def check_arb_rebuild_script_api(npm):
    private_api_check(npm, "arb-rebuild-script", "arb-rebuild-script.jsonl", {"direct": 208, "protection": 6})


def check_arb_rebuild_entry_api(npm):
    private_api_check(npm, "arb-rebuild-entry", "arb-rebuild-entry.jsonl", {"direct": 224, "protection": 0})


def check_arb_isolated_graph_api(npm):
    private_api_check(npm, "arb-isolated-graph", "arb-isolated-graph.jsonl", {"direct": 3264, "protection": 6})


def check_arb_isolated_key_api(npm):
    private_api_check(npm, "arb-isolated-key", "arb-isolated-key.jsonl", {"direct": 1104, "protection": 12})


def check_arb_isolated_tree_api(npm):
    private_api_check(npm, "arb-isolated-tree", "arb-isolated-tree.jsonl", {"direct": 396, "protection": 7})


def check_arb_reify_trees_api(npm):
    private_api_check(npm, "arb-reify-trees", "arb-reify-trees.jsonl", {"direct": 960, "protection": 6})


def check_arb_reify_linked_api(npm):
    private_api_check(npm, "arb-reify-linked", "arb-reify-linked.jsonl", {"direct": 384, "protection": 5})


def check_arb_reify_finish_api(npm):
    private_api_check(npm, "arb-reify-finish", "arb-reify-finish.jsonl", {"direct": 600, "protection": 6})


def check_arb_reify_save_api(npm):
    private_api_check(npm, "arb-reify-save", "arb-reify-save.jsonl", {"direct": 738, "protection": 16})


def check_arb_reify_retire_api(npm):
    private_api_check(npm, "arb-reify-retire", "arb-reify-retire.jsonl", {"direct": 384, "protection": 8})


def check_arb_reify_path_api(npm):
    private_api_check(npm, "arb-reify-path", "arb-reify-path.jsonl", {"direct": 219, "protection": 15})


def check_arb_reify_sparse_api(npm):
    private_api_check(npm, "arb-reify-sparse", "arb-reify-sparse.jsonl", {"direct": 256, "protection": 7, "contrasts": 1})


def check_arb_reify_link_api(npm):
    private_api_check(npm, "arb-reify-link", "arb-reify-link.jsonl", {"direct": 640, "protection": 13})


def check_arb_reify_patch_api(npm):
    private_api_check(npm, "arb-reify-patch", "arb-reify-patch.jsonl", {"direct": 224, "protection": 7})


def check_arb_reify_contents_api(npm):
    private_api_check(npm, "arb-reify-contents", "arb-reify-contents.jsonl",
                      {"direct": 773, "protection": 10, "contrasts": 2}, synchronize_io=True)


def check_arb_reify_extract_api(npm):
    private_api_check(npm, "arb-reify-extract", "arb-reify-extract.jsonl",
                      {"direct": 132, "protection": 26, "contrasts": 2})


def check_arb_reify_node_api(npm):
    private_api_check(npm, "arb-reify-node", "arb-reify-node.jsonl", {"direct": 768, "protection": 7})


def check_arb_reify_unpack_api(npm):
    private_api_check(npm, "arb-reify-unpack", "arb-reify-unpack.jsonl", {"direct": 768, "protection": 6})


def check_arb_reify_bundles_api(npm):
    private_api_check(npm, "arb-reify-bundles", "arb-reify-bundles.jsonl",
                      {"direct": 1812, "protection": 6}, synchronize_io=True)


def check_arb_reify_restore_api(npm):
    private_api_check(npm, "arb-reify-restore", "arb-reify-restore.jsonl", {"direct": 448, "protection": 14})


def check_arb_reify_build_api(npm):
    private_api_check(npm, "arb-reify-build", "arb-reify-build.jsonl", {"direct": 528, "protection": 6})


def check_arb_reify_trash_api(npm):
    private_api_check(npm, "arb-reify-trash", "arb-reify-trash.jsonl", {"direct": 136, "protection": 26})


def check_arb_reify_sweep_api(npm):
    private_api_check(npm, "arb-reify-sweep", "arb-reify-sweep.jsonl", {"direct": 288, "protection": 12})


def check_arb_reify_packages_api(npm):
    private_api_check(npm, "arb-reify-packages", "arb-reify-packages.jsonl", {"direct": 520, "protection": 6})


def check_arb_report_inventory_api(npm):
    private_api_check(npm, "arb-report-inventory", "arb-report-inventory.jsonl", {"direct": 385, "protection": 8})


def check_arb_reify_entry_api(npm):
    private_api_check(npm, "arb-reify-entry", "arb-reify-entry.jsonl", {"direct": 288, "protection": 6})


def check_arb_report_request_api(npm):
    private_api_check(npm, "arb-report-request", "arb-report-request.jsonl", {"direct": 576, "protection": 6})


def check_arb_report_item_api(npm):
    private_api_check(npm, "arb-report-item", "arb-report-item.jsonl", {"direct": 2187, "protection": 8})


def check_arb_report_choice_api(npm):
    private_api_check(npm, "arb-report-choice", "arb-report-choice.jsonl", {"direct": 1760, "protection": 8})


def check_arb_report_graph_api(npm):
    private_api_check(npm, "arb-report-graph", "arb-report-graph.jsonl", {"direct": 390, "protection": 7})


def check_arb_report_range_api(npm):
    private_api_check(npm, "arb-report-range", "arb-report-range.jsonl", {"direct": 522, "protection": 8})


def check_arb_report_cache_api(npm):
    private_api_check(npm, "arb-report-cache", "arb-report-cache.jsonl", {"direct": 48, "protection": 12})


def check_arb_report_calculator_api(npm):
    private_api_check(npm, "arb-report-calculator", "arb-report-calculator.jsonl", {"direct": 524, "protection": 7})


def check_arb_report_load_api(npm):
    private_api_check(npm, "arb-report-load", "arb-report-load.jsonl", {"direct": 320, "protection": 0})


def check_arb_reify_public_api(npm):
    private_api_check(npm, "arb-reify-public", "arb-reify-public.jsonl", {"direct": 72, "protection": 0})


def check_arb_lock_string_api(npm):
    private_api_check(npm, "arb-lock-string", "arb-lock-string.jsonl", {"direct": 240, "protection": 0})


def check_arb_prune_api(npm):
    private_api_check(npm, "arb-prune", "arb-prune.jsonl",
                      {"direct": 55, "protection": 0}, synchronize_io=True)


def check_arb_dedupe_api(npm):
    private_api_check(npm, "arb-dedupe", "arb-dedupe.jsonl", {"direct": 1024, "protection": 12})


def check_arb_audit_api(npm):
    private_api_check(npm, "arb-audit", "arb-audit.jsonl", {"direct": 1408, "protection": 12})


def check_arb_sweep_owner_api(npm):
    private_api_check(npm, "arb-sweep-owner", "arb-sweep-owner.jsonl", {"direct": 48, "protection": 9})


def check_arb_ideal_session_api(npm):
    private_api_check(npm, "arb-ideal-session", "arb-ideal-session.jsonl", {"direct": 28, "protection": 5})


def check_arb_reify_session_api(npm):
    private_api_check(npm, "arb-reify-session", "arb-reify-session.jsonl",
                      {"direct": 16, "contrasts": 4, "protection": 8})


def check_arb_ideal_missing_api(npm):
    private_api_check(npm, "arb-ideal-missing", "arb-ideal-missing.jsonl", {"direct": 48, "protection": 6})


def check_arb_reify_global_api(npm):
    private_api_check(npm, "arb-reify-global", "arb-reify-global.jsonl", {"direct": 20, "protection": 17})


def check_arb_global_bin_api(npm):
    private_api_check(npm, "arb-global-bin", "arb-global-bin.jsonl", {"direct": 24, "protection": 24})


def check_arb_ideal_locator_api(npm):
    private_api_check(npm, "arb-ideal-locator", "arb-ideal-locator.jsonl", {"direct": 64, "protection": 15})


def check_arb_ideal_damaged_api(npm):
    private_api_check(npm, "arb-ideal-damaged", "arb-ideal-damaged.jsonl", {"direct": 72, "protection": 21})
