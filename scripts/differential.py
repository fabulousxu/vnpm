"""Compare vnpm with a temporary export of the pinned npm commit, offline."""

import ast
import differential_jobs
import inspect
import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from binary_data import check_binary_data
from check_doctor import check_doctor
from check_doctor_tls import check_versions as check_doctor_versions
from check_diff import check_patches
from check_diff_cli import cases as diff_cases, check_integrity_boundary
from check_diff_files import check_diff_files, check_utf8
from check_placement import check_placement
from check_place import check_place
from check_requirements import check_requirements
from check_ideal import check_ideal
from check_replacement_alias import check_alias_tree, check_alias_install, check_alias_peers
from check_slot_replacement import check_slot_tree, check_shadow_tree, check_shadow_install
from check_ideal_disk import check_disk
from check_before_edit import check_before_edit_trees, check_before_edit_install
from check_inherited import check_inherited_trees, check_inherited_install
from check_solve import check_solve
from check_prefetch import check_prefetch
from check_install_order import check_install_order
from check_save_order import check_lock_order, check_manifest_order, check_yarn_order
from check_hidden_transplant import check_hidden_transplant
from check_registry_locked import check_registry_locked, check_registry_recovery
from check_legacy_registry import check_legacy_registry, check_workspace_aliases
from check_save_ranges import check_missing_add, check_save_ranges
from check_local_dedupe import check_local_dedupe
from check_package_extensions import check_extensions
from check_transform import check_transform
from check_transform_cli import check_transform_cli
from check_module_install import check_module_install
from check_module_cycle import check_module_cycle
from check_patched_dependencies import check_patch_selectors
from check_yarn import check_yarn
from check_ci import check_ci
from check_ci_sequences import check_ci_sequences
from check_install_diff import check_install_diff, check_install_output
from check_isolated import check_isolated
from check_lock_tree import check_lock_tree
from check_install_cli import check_install_cli
from check_reify import check_reify
from check_install_links import check_links
from check_extract import check_extract
from check_bin_links import check_bin_links
from check_sibling_bins import check_sibling_bins
from check_rebuild_scripts import check_rebuild_scripts
from check_root_lifecycle import check_root_lifecycle
from check_install_orphans import check_install_orphans
from check_install_aliases import check_install_aliases
from check_tree_commands import check_tree_commands
from check_tree_mutations import check_tree_mutations
from check_tree_paths import check_tree_paths
from check_tree_links import check_tree_links
from check_ci_orphans import check_ci_orphans
from check_install_native import check_install_native
from check_dependency_scripts import check_dependency_scripts
from check_script_options import check_script_options, check_script_review
from check_linked_scripts import check_linked_scripts
from check_link_scripts import check_link_scripts
from check_implicit_scripts import check_implicit_scripts
from check_prepare import check_prepare
from check_browse import check_browse
from check_rebuild import check_rebuild
from check_retention import check_retention
from check_install_registry import check_install_registry, check_registry_source
from check_install_versions import check_install_versions
from check_registry_duplicates import check_registry_duplicates
from check_document_eviction import check_document_eviction
from check_peer_fallback import check_fallback_trees, check_fallback_install
from check_peer_optional_install import check_peer_optional_install
from check_displaced_peer import check_displaced_trees, check_displaced_install
from check_install_patch import check_install_patch
from check_install_global import check_install_global
from check_builtin import check_builtin
from benchmark import check_workloads
from check_nested_install import check_nested_install
from check_nested_registry import check_nested_registry
from check_peer_reports import check_peer_reports
from check_peer_errors import check_peer_errors
from check_peer_scope import check_peer_scope
from check_install_linked import check_install_linked
from check_linked_workspaces import check_linked_workspaces
from check_install_bundles import check_install_bundles
from check_link import check_link
from check_patch_apply import check_patch_apply
from check_patch_catalog import check_patch_catalog
from check_patch_add import check_patch_add
from check_patch_create import check_patch_create
from check_patch_commit import check_patch_commit
from check_patch_cycle import check_patch_cycle
from check_patch_rollback import check_patch_rollback
from check_patch_update import check_patch_update
from check_dependencies import check_dependencies
from check_override_sets import check_override_sets, check_override_install, cli_cases as override_cases
from check_pack import check_pack
from check_pack_registry import check_pack_registry
from check_pack_cycle import check_pack_cycle
from check_deprecate import check_deprecate
from check_dist_tag import check_dist_tag
from check_oidc import check_oidc
from check_publish_cli import check_publish_cli
from check_publish_sources import check_publish_sources
from check_publish_provenance import check_publish_provenance
from check_attestation_services import check_attestation_services
from check_attestation_files import check_attestation_files
from check_publish_diagnostics import check_publish_diagnostics
from check_unpublish import check_unpublish
from check_stage import check_stage
from check_stage_download import check_stage_download
from check_whoami import check_whoami
from check_logout import check_logout
from check_membership import check_membership
from check_access import check_access
from check_owner import check_owner
from check_trust import check_trust
from check_mfa import check_mfa
from check_login import check_login
from check_user_prompts import check_user_prompts
from check_web_mfa import check_web_mfa
from check_token import check_token, token_data
from check_profile import check_profile
from check_two_factor import check_two_factor
from check_audit_bulk import check_audit_bulk
from check_audit_error import check_audit_error
from check_audit_cli import check_audit_cli
from check_quick_audit import check_quick_audit
from check_audit_fix import check_audit_fix
from check_query_vuln import check_query_vuln
from check_audit_signatures import check_audit_signatures
from check_package_url import check_package_url,check_urls
from check_qr import check_qr
from check_audit_report import check_audit_report
from check_signatures import check_signatures
from check_registry_signature import check_registry_signature
from check_advisory import check_advisory
from check_stage_cycle import check_stage_cycle
from check_packlist import check_packlist
from check_pack_patterns import check_pack_patterns
from check_bundles import check_bundles, cases as bundle_cases
from check_writer import check_writer
from check_extension import cases as extension_cases
from check_argv import check_argv
from config_data import check_defaults
from config_catalog import check_catalog
from ci_data import check_vendors
from check_completion import check_completion
from check_completion_pipe import check_completion_pipe
from check_release_completion import check_release_completion
from check_completion_fields import check_completion_fields
from check_trace import check_trace
from check_display_output import check_display_output
from check_log_limits import check_limits, check_log_numbers
from check_config import date_cases, numeric_cases as numeric_config_cases, url_cases as url_config_cases
from check_config_roundtrip import check_projection
from check_config_names import check_config_names
from check_config_switches import check_config_switches
from check_quoted_numbers import check_quoted_numbers
from check_config import auth_cases, editor_cases, mask_cases, read_cases, typed_writes, validation_cases, write_cases
from check_env_views import expanded_cases, spelling_cases
from check_config_input import interpolation_cases
from check_config import agent_input_cases, check_config_sequences, editor_words, ordered_config_cases, trimmed_writes
from check_config_local import cases as local_address_cases, check_no_addresses
from check_manifest_numbers import check_manifest_numbers, check_pkg_numbers
from check_pkg import check_pkg_sequences, dependency_order_cases, edit_cases, fix_cases, get_cases
from check_pkg_scale import check_pkg_scale, overlap_cases
from check_normalize import check_normalize
from check_init import init_cases, workspace_init_cases
from check_custom_init import check_custom_init
from check_prompt import check_prompt
from check_npx import check_npx
from check_exec import check_exec
from check_exec_order import check_exec_order
from check_exec_tty import check_ci_info, check_exec_tty
from check_exec_sources import check_exec_sources
from check_exec_git import check_exec_pins
from check_exec_owners import check_exec_owners
from check_exec_lock import check_exec_lock
from check_exec_command import check_exec_command
from check_external_init import check_external_init
from check_create import check_create, unsupported_initializers
from check_lock import check_lock
from check_hidden import check_hidden
from check_lock_save import check_save
from check_slot_names import check_slot_names, slot_cli, check_replacements, duplicate_slots
from check_graph import DECLARATION_ORACLE, NODE_ORACLE as GRAPH_ORACLE
from check_graph import check_declarations, check_validity, check_tree, check_flags, check_overrides
from check_virtual import check_virtual
from check_actual import check_actual
from check_installed import check_installed
from check_ancestors import check_ancestors
from check_ls import listing_cases
from check_ls_lock import check_lock_listings
from check_explain import explain_cases
from check_fund import funding_cases, check_sources
from license_data import check_license_data, check_licenses
from check_semver import check_coerce, check_increment, check_ranges, check_versions
from check_relations import check_relations
from check_selectors import check_selectors
from check_query_cli import cases as query_cli_cases, unicode_query_cases
from check_workspace_names import cases as workspace_name_cases
from check_query_updates import cases as query_update_cases
from check_sbom import check_sbom
from check_proxy import check_proxy_rules, check_cli as check_proxy_cli
from check_tls import check_tls
from check_credentials import cases as credential_cases, check_boundaries, check_path_boundary
from check_tarball import cases as tarball_cases, check_roundtrips
from check_contents import check_contents
from check_archive import check_archive, check_archive_rejections, check_gzip
from check_registry_manifest import cases as registry_funding_cases, check_manifests
from check_pick import check_pick, check_platform
from check_integrity import check_integrity
from check_cache import check_cache
from check_native import check_native
from check_cache_cli import cases as cache_cases
from check_cache_verify import check_mutations
from check_ping import check_ping
from check_fetch import check_fetch
from check_package_read import check_package_read
from check_submit import check_submit
from check_publish import check_publish
from check_provenance import check_provenance
from check_attestation_options import check_attestation_options
from check_sigstore import check_sigstore
from check_publish_manifest import check_publish_manifest
from check_view import cases as view_cases, local_cases as local_view_cases, check_display
from check_registry_cli import check_registry_cases
from check_outdated import cases as outdated_cases, check_outdated_snapshots
from check_search import cases as search_cases, local_cases as local_search_cases, check_patterns
from check_dev_engines import check_dev_engines
from check_signals import check_signals
from check_allow_scripts import check_allow_scripts, check_install_events
from check_approval_writer import check_approval_writer
from check_script_commands import check_script_commands
from check_run import check_run
from check_workspace_update import check_workspace_update
from check_release_projects import verify_projects
from check_version import change_cases, list_cases
from check_git_source import check_git_source
from check_git_refs import check_complex_refs
from check_git_checkout_matrix import check_git_checkout_matrix
from check_git_install import check_git_install, check_git_install_remote
from check_git_locked import check_git_locked
from check_git_attributes import check_git_attributes
from check_git_remote import check_git_remote
from check_git_ssh import check_git_ssh, check_git_ssh_api
from check_git_retry import check_git_retry
from check_git_modules import check_git_modules
from check_git_prepare import check_git_prepare
from check_git_bins import check_git_bins
from check_git_hosted import check_git_hosted
from check_git import check_git
from check_env import check_env
from check_config_terminals import check_config_terminals
from check_spinner import check_spinner
from check_progress import check_progress
from check_dependency_config import check_dependency_config
from check_dependency_environment import check_dependency_environment
from check_environment_scale import check_environment_scale
from check_export_order import check_agent_sources, check_export_order
from check_package_environment import check_package_boundaries, check_package_environment
from check_viewer_terminals import check_viewer_terminals
from check_registry_colors import check_preview_colors, check_registry_colors
from check_spec import check_registry, check_specs
from package_data import check_names_data
from check_lifecycle import check_script_data, version_hooks
from check_error_context import check_error_context
from check_error_messages import check_error_messages
from check_error_cli import check_error_cli
from check_ini import check_config_documents, check_ini, check_ini_limits
from check_data import check_ascii_order, check_interpolation, check_inspect, check_json, check_json_errors, check_query, check_suggest
from check_help import check_search, check_manual
from check_workspaces import check_selection, discovery_cases
from check_workspace_errors import errors as workspace_errors, names as workspace_names
from check_workspace_errors import check_keys as check_workspace_keys, key_cli as workspace_key_cases
from check_workspace_patterns import check_virtual as check_workspace_virtual
from check_workspace_patterns import check_disk as check_workspace_disk, cli_cases as workspace_disk_cases
from check_workspace_patterns import sibling_cli as workspace_sibling_cases
from check_workspace_patterns import locale_cli as workspace_locale_cases, link_cli as workspace_link_cases
from check_workspace_patterns import check_filters as check_workspace_filters, filter_cli as workspace_filter_cases
from check_cli import build_path_cases, check_cases, path_cases, startup_directories, usage_cases, unknown_cases
from help_data import check_data, metadata
from check_manual import check_manual_snapshots
from check_update_notifier import check_update_notifier
from check_exit_handler import check_exit_handler
from check_flat_doc import check_flat_doc
from check_matrix import check_matrix
from check_workspace_api import check_workspace_api
from check_paths import check_paths
from check_arborist import check_options as check_arborist_options
from check_arborist_cli import check_arborist_cli, check_yarn_trees
from check_arborist_errors import check_errors as check_arborist_errors
from check_arborist_events import check_events as check_arborist_events
from check_arborist_ideal import check_ideal as check_arborist_ideal
from check_arborist_log import check_fetch_log
from check_arborist_reify import check_reify as check_arborist_reify
from check_arborist_registry import check_registry_install as check_arborist_registry
from check_arborist_integrity import check_integrity as check_arborist_integrity
from check_arborist_policy import check_strict as check_arborist_policy
from check_arborist_hooks import check_hooks as check_arborist_hooks
from check_arborist_audit import check_audit as check_arborist_audit
from check_arborist_fix import check_fix as check_arborist_fix
from check_arborist_reaudit import check_reaudit as check_arborist_reaudit
from check_arborist_picker import check_picker as check_arborist_picker
from check_arborist_labels import check_labels as check_arborist_labels
from check_arborist_overlap import check_overlap as check_arborist_overlap
from check_arborist_repair_errors import check_repair_errors as check_arborist_repair_errors
from check_arborist_diagnostics import check_diagnostics as check_arborist_diagnostics
from check_arborist_advisories import check_advisories as check_arborist_advisories
from check_arborist_parallel import check_parallel as check_arborist_parallel
from check_arborist_quick import check_quick as check_arborist_quick
from check_arborist_retirement import check_retirement as check_arborist_retirement
from check_arborist_timing import check_timing as check_arborist_timing
from check_arborist_rejections import check_rejections as check_arborist_rejections
from check_arborist_query import check_queries as check_arborist_queries
from check_api_binary import check_api_binary
from check_api_arb import check_arb_canonical_api, check_arb_selectors_api, check_arb_match_api
from check_api_arb import check_arb_apply_api, check_arb_hash_api, check_arb_discovery_api
from check_api_arb import check_arb_loader_api, check_arb_transform_api, check_arb_changes_api
from check_api_arb import check_arb_paths_api, check_arb_case_map_api, check_arb_debug_api
from check_api_arb import check_arb_inventory_api, check_arb_client_api, check_arb_spec_api
from check_api_arb import check_arb_lock_spec_api, check_arb_resolution_api, check_arb_age_api
from check_api_arb import check_arb_validity_api, check_arb_identity_api, check_arb_registry_api
from check_api_arb import check_arb_patches_api, check_arb_patch_file_api, check_arb_nesting_api
from check_api_arb import check_arb_gather_api, check_arb_optional_api, check_arb_peer_sets_api
from check_api_arb import check_arb_flags_api, check_arb_overrides_api, check_arb_edge_api
from check_api_arb import check_arb_printable_api, check_arb_tree_check_api, check_arb_yarn_api
from check_api_arb import check_arb_lock_meta_api, check_arb_legacy_lock_api, check_arb_lock_document_api
from check_api_arb import check_arb_hidden_lock_api, check_arb_lock_load_api, check_arb_lock_edge_api
from check_api_arb import check_arb_lock_format_api, check_arb_legacy_write_api, check_arb_lock_commit_api
from check_api_arb import check_arb_lock_save_api, check_arb_dependencies_api, check_arb_node_flags_api
from check_api_arb import check_arb_node_info_api, check_arb_node_bundle_api, check_arb_node_explain_api
from check_api_arb import check_arb_node_bins_api, check_arb_node_overrides_api, check_arb_node_deps_api
from check_api_arb import check_arb_node_relations_api, check_arb_node_data_api, check_arb_node_move_api
from check_api_arb import check_arb_node_root_api, check_arb_link_api, check_arb_query_plan_api
from check_api_arb import check_arb_query_match_api, check_arb_query_updates_api, check_arb_query_notices_api
from check_api_arb import check_arb_query_api, check_arb_tracker_api, check_arb_realpath_api
from check_api_arb import check_arb_isolated_api, check_arb_diff_action_api, check_arb_diff_scope_api
from check_api_arb import check_arb_diff_tree_api, check_arb_placement_api, check_arb_place_conflict_api
from check_api_arb import check_arb_place_prune_api, check_arb_place_api, check_arb_signals_api
from check_api_arb import check_arb_packument_cache_api, check_arb_install_scripts_api
from check_api_arb import check_arb_script_identity_api, check_arb_script_policy_api, check_arb_review_api
from check_api_arb import check_arb_constructor_api, check_arb_workspace_set_api, check_arb_workspace_map_api
from check_api_arb import check_arb_manifest_api, check_arb_workspace_disk_api, check_arb_virtual_edges_api
from check_api_arb import check_arb_virtual_api, check_arb_actual_paths_api, check_arb_actual_api
from check_api_arb import check_arb_install_checks_api, check_arb_ideal_settings_api
from check_api_arb import check_arb_ideal_checks_api, check_arb_ideal_finish_api
from check_api_arb import check_arb_ideal_extensions_api, check_arb_ideal_queue_api, check_arb_ideal_init_api
from check_api_arb import check_arb_ideal_flags_api, check_arb_ideal_problems_api, check_arb_ideal_updates_api
from check_api_arb import check_arb_ideal_add_api, check_arb_ideal_report_api, check_arb_ideal_requests_api
from check_api_arb import check_arb_ideal_tasks_api, check_arb_ideal_inflate_api, check_arb_ideal_manifest_api
from check_api_arb import check_arb_ideal_candidate_api, check_arb_ideal_edge_api, check_arb_ideal_peers_api
from check_api_arb import check_arb_ideal_placement_api, check_arb_ideal_links_api, check_arb_ideal_build_api
from check_api_arb import check_arb_ideal_fetch_api, check_arb_ideal_extract_api, check_arb_ideal_entry_api
from check_api_arb import check_arb_rebuild_scope_api, check_arb_rebuild_set_api, check_arb_rebuild_queue_api
from check_api_arb import check_arb_bin_check_api, check_arb_bin_file_api, check_arb_bin_links_api
from check_api_arb import check_arb_reify_failure_api, check_arb_rebuild_script_api
from check_api_arb import check_arb_rebuild_entry_api, check_arb_isolated_graph_api
from check_api_arb import check_arb_isolated_key_api, check_arb_isolated_tree_api, check_arb_reify_trees_api
from check_api_arb import check_arb_reify_linked_api, check_arb_reify_finish_api, check_arb_reify_save_api
from check_api_arb import check_arb_reify_retire_api, check_arb_reify_path_api, check_arb_reify_sparse_api
from check_api_arb import check_arb_reify_link_api, check_arb_reify_patch_api, check_arb_reify_contents_api
from check_api_arb import check_arb_reify_extract_api, check_arb_reify_node_api, check_arb_reify_unpack_api
from check_api_arb import check_arb_reify_bundles_api, check_arb_reify_restore_api, check_arb_reify_build_api
from check_api_arb import check_arb_reify_trash_api, check_arb_reify_sweep_api, check_arb_reify_packages_api
from check_api_arb import check_arb_report_inventory_api, check_arb_reify_entry_api
from check_api_arb import check_arb_report_request_api, check_arb_report_item_api, check_arb_report_choice_api
from check_api_arb import check_arb_report_graph_api, check_arb_report_range_api, check_arb_report_cache_api
from check_api_arb import check_arb_report_calculator_api, check_arb_report_load_api
from check_api_arb import check_arb_reify_public_api, check_arb_lock_string_api, check_arb_prune_api
from check_api_arb import check_arb_dedupe_api, check_arb_audit_api, check_arb_sweep_owner_api
from check_api_arb import check_arb_reify_session_api
from check_api_arb import check_arb_ideal_session_api, check_arb_ideal_missing_api, check_arb_reify_global_api
from check_api_arb import check_arb_global_bin_api, check_arb_ideal_locator_api, check_arb_ideal_damaged_api
from check_api_config import (check_config_text_api, check_config_types_api, check_config_fields_api,
                              check_config_store_api, check_config_notice_api, check_config_load_api,
                              check_config_project_api, check_config_env_api, check_config_credential_api,
                              check_config_validate_api, check_config_save_api, check_config_definition_api,
                              check_config_help_api, check_config_catalog_api, check_config_projection_api,
                              check_config_selection_api, check_config_agent_api, check_config_errors_api, check_config_integrated_api)
from check_api_exec import check_exec_pure_api
from check_api_exec_git import check_exec_git_api
from check_api_exec import (check_exec_lookup_api, check_exec_review_api, check_exec_run_api,
                            check_exec_live_api, check_exec_lock_api, check_exec_actual_api,
                            check_exec_discover_api, check_exec_cache_api, check_exec_manifest_api,
                            check_exec_channel_api, check_exec_solve_api, check_exec_reify_api, check_exec_calls_api,
                            check_exec_entry_api)
from check_api_publish import check_withdraw_api, check_submission_api, check_proof_api, check_ci_api
from check_api_diff import check_diff_format_api, check_diff_untar_api, check_diff_installed_api, \
    check_diff_fetch_api, check_diff_pair_api, check_diff_buffer_api
from check_api_pack import (check_pack_source, check_pack_tree, check_pack_store, check_pack_directory, check_pack_digest,
                            check_pack_file, check_pack_remote, check_pack_download, check_packument, check_pack_pick,
                            check_pack_claims, check_pack_metadata, check_api_pack_registry, check_pack_signatures,
                            check_pack_attestations, check_pack_entry)
from check_api_git import check_api_git
from check_api_pack_git import check_hosted_api
from check_api_pack_local import check_local_api
from check_api_pack_network import check_git_network_api
from check_api_git_retry import check_git_retry_api
from check_api_git_prepare import check_git_hooks_api
from check_api_git_hosted import check_git_discovery, check_git_recovery, check_git_format
from check_api_version import check_api_version, check_api_documents, check_hook_env, check_version_live
from check_api_values import check_api_values
from check_chars import check_chars
from check_url_data import check_url_data
from check_git_pages import check_git_pages
from check_api_funding import check_api_tree
from check_api_read import check_api_read
from check_api_membership import check_membership_plan, check_membership_live, check_api_access
from check_api_registry import check_api_registry, check_api_http, check_api_stream, check_api_search
from check_launchers import check_launchers, help_cases as launcher_help_cases
from check_options import check_options, negated_commands
from reference import BIN, REVISION, ROOT, check_temp_root, export_reference, isolated_env
from root_ledger import check_root_evidence


def check_names(npm, env):
    # Use upstream deref directly, including its bundled abbrev implementation.
    oracle = r"""
        const {commands, aliases, deref} = require('./lib/utils/cmd-list.js')
        const cases = new Set(['', 'thisisnotacommand', 'birthday', 'Install', '安装', '--'])
        for (const key of [...commands, ...Object.keys(aliases)]) {
          for (let i = 1; i <= key.length; ++i) {
            const prefix = key.slice(0, i)
            cases.add(prefix)
            cases.add(prefix.replace(/-([a-z])/g, (_, c) => c.toUpperCase()))
          }
        }
        const inputs = [...cases]
        console.log(JSON.stringify({commands, aliases, inputs, results: inputs.map(deref)}))
    """
    expected = json.loads(subprocess.check_output(
        ["node", "--no-global-search-paths", "-e", oracle], cwd=npm, env=env, timeout=30
    ))
    inputs = expected["inputs"]
    actual = json.loads(subprocess.check_output(
        [BIN / "resolveProbe", *inputs], cwd=npm.parent / "project", env=env, timeout=30
    ))
    for field in ("commands", "aliases"):
        if actual[field] != expected[field]:
            raise SystemExit(f"{field} differ: npm={expected[field]!r}, vnpm={actual[field]!r}")
    for key, want, got in zip(inputs, expected["results"], actual["results"], strict=True):
        if want != got:
            raise SystemExit(f"{key!r}: npm={want!r}, vnpm={got!r}")
    print(f"Catalog and {len(inputs)} command-name inputs match npm {REVISION[:12]}.")


def run_version(base, argv):
    base.mkdir()
    env = isolated_env(base)
    proc = subprocess.run(argv, cwd=base / "project", env=env, capture_output=True, timeout=30)
    if any((base / "cache").iterdir()):
        raise SystemExit(f"{argv!r} wrote cache entries during version lookup")
    return proc.returncode, proc.stdout, proc.stderr


def preflight(program, namespace):
    """Detect import shadowing and call-shape errors before the first fixture."""
    tree = ast.parse(program)
    bindings = {}
    for node in tree.body:
        if isinstance(node, ast.ImportFrom):
            names = [item.asname or item.name for item in node.names]
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            names = [node.name]
        else:
            continue
        for name in names:
            if name.startswith("check_"):
                if name in bindings:
                    raise ValueError(f"{name} bound twice at lines {bindings[name]} and {node.lineno}")
                bindings[name] = node.lineno
    for call in ast.walk(tree):
        if not isinstance(call, ast.Call) or not isinstance(call.func, ast.Name):
            continue
        name = call.func.id
        if name.startswith("check_"):
            try:
                inspect.signature(namespace[name]).bind(*call.args, **{kw.arg: kw.value for kw in call.keywords})
            except (KeyError, TypeError) as error:
                raise ValueError(f"{name} at line {call.lineno} cannot be called as written") from error


def main(*, jobs=1, _group=None):
    check_temp_root()
    preflight(Path(__file__).read_text(), globals())
    groups = differential_jobs.Groups()

    @groups.group
    def baseline():
        check_native()
        subprocess.run([sys.executable, ROOT / "scripts/check_platform_matrix.py", "--local"], cwd=ROOT, check=True)
        for suite in ("test_platform_matrix", "test_smoke_inputs", "test_smoke_snapshot", "test_workspace_routes",
                      "test_reference", "test_peer_reports", "test_root_ledger", "test_differential_jobs"):
            subprocess.run([sys.executable, ROOT / f"scripts/{suite}.py"], cwd=ROOT, check=True)
        check_names(npm, env)
        check_argv(npm, env, BIN / "argvProbe")
        check_options(npm, env, BIN / "argvProbe")
        check_paths(npm, env, BIN / "dataProbe")

    @groups.group
    def values_and_formats():
        check_api_values(npm, env)
        check_chars(env)
        check_url_data(env)
        check_git_pages(env)
        check_api_tree(npm, env)
        check_api_read(npm)
        check_membership_plan(npm, env)

    @groups.group
    def registry_api():
        check_api_registry(npm)
        check_api_http(npm)
        check_api_stream(npm, env)

    @groups.group
    def registry_streams():
        check_membership_live(npm)
        check_api_access(npm)
        check_api_search(npm)

    @groups.group
    def version_api():
        check_api_version(npm, env)
        check_api_documents(npm)
        check_hook_env(npm)
        check_api_git(npm)
        check_version_live(npm)
        check_api_binary(npm)

    @groups.group
    def pack_api():
        check_pack_source(npm)
        check_pack_tree(npm)
        check_pack_store(npm)
        check_pack_directory(npm)
        check_pack_digest(npm)
        check_pack_file(npm)
        check_pack_remote(npm)
        check_pack_download(npm)

    @groups.group
    def pack_images():
        check_packument(npm)
        check_pack_pick(npm)
        check_pack_claims(npm)
        check_pack_metadata(npm)
        check_api_pack_registry(npm)
        check_pack_signatures(npm)
        check_pack_attestations(npm)

    @groups.group
    def git_api():
        check_hosted_api(npm)
        check_local_api(npm)
        check_git_network_api(npm)
        check_git_ssh_api(npm, env)
        check_git_retry_api(npm)
        check_git_discovery(npm)
        check_git_recovery(npm)
        check_git_format(npm)
        check_git_hooks_api(npm)
        check_pack_entry(npm)

    @groups.group
    def diff_api():
        check_diff_format_api(npm)
        check_diff_buffer_api(npm)
        check_diff_untar_api(npm)
        check_diff_installed_api(npm)
        check_diff_fetch_api(npm)
        check_diff_pair_api(npm)

    @groups.group
    def publish_api():
        check_withdraw_api(npm)
        check_submission_api(npm)
        check_proof_api(npm)
        check_ci_api(npm)

    @groups.group
    def config_api():
        check_config_text_api(npm)
        check_config_types_api(npm)
        check_config_fields_api(npm)
        check_config_store_api(npm)
        check_config_notice_api(npm)
        check_config_load_api(npm)
        check_config_project_api(npm)
        check_config_env_api(npm)
        check_config_credential_api(npm)
        check_config_validate_api(npm)
        check_config_save_api(npm)
        check_config_definition_api(npm)
        check_config_help_api(npm)
        check_config_catalog_api(npm)
        check_config_projection_api(npm)
        check_config_selection_api(npm)
        check_config_agent_api(npm)
        check_config_errors_api(npm)
        check_config_integrated_api(npm)
        check_flat_doc(BIN / "vnpm")

    @groups.group
    def graph_api():
        check_arb_canonical_api(npm)
        check_arb_selectors_api(npm)
        check_arb_match_api(npm)
        check_arb_apply_api(npm)
        check_arb_hash_api(npm)
        check_arb_discovery_api(npm)
        check_arb_loader_api(npm)
        check_arb_transform_api(npm)
        check_arb_changes_api(npm)
        check_arb_paths_api(npm)
        check_arb_case_map_api(npm)
        check_arb_debug_api(npm)
        check_arb_inventory_api(npm)
        check_arb_client_api(npm)
        check_arb_spec_api(npm)
        check_arb_lock_spec_api(npm)
        check_arb_resolution_api(npm)
        check_arb_age_api(npm)
        check_arb_validity_api(npm)
        check_arb_identity_api(npm)
        check_arb_registry_api(npm)
        check_arb_patches_api(npm)
        check_arb_patch_file_api(npm)
        check_arb_nesting_api(npm)
        check_arb_gather_api(npm)
        check_arb_optional_api(npm)
        check_arb_peer_sets_api(npm)
        check_arb_flags_api(npm)
        check_arb_overrides_api(npm)
        check_arb_edge_api(npm)
        check_arb_printable_api(npm)
        check_arb_tree_check_api(npm)

    @groups.group
    def lock_api():
        check_arb_yarn_api(npm)
        check_arb_lock_meta_api(npm)
        check_arb_legacy_lock_api(npm)
        check_arb_lock_document_api(npm)
        check_arb_hidden_lock_api(npm)
        check_arb_lock_load_api(npm)
        check_arb_lock_edge_api(npm)
        check_arb_lock_format_api(npm)
        check_arb_legacy_write_api(npm)
        check_arb_lock_commit_api(npm)
        check_arb_lock_save_api(npm)

    @groups.group
    def nodes_api():
        check_arb_dependencies_api(npm)
        check_arb_node_flags_api(npm)
        check_arb_node_info_api(npm)
        check_arb_node_bundle_api(npm)
        check_arb_node_explain_api(npm)
        check_arb_node_bins_api(npm)
        check_arb_node_overrides_api(npm)
        check_arb_node_deps_api(npm)
        check_arb_node_relations_api(npm)
        check_arb_node_data_api(npm)
        check_arb_node_move_api(npm)
        check_arb_node_root_api(npm)
        check_arb_link_api(npm)
        check_arb_query_plan_api(npm)
        check_arb_query_match_api(npm)
        check_arb_query_updates_api(npm)
        check_arb_query_notices_api(npm)
        check_arb_query_api(npm)
        check_arb_tracker_api(npm)
        check_arb_realpath_api(npm)
        check_arb_isolated_api(npm)
        check_arb_diff_action_api(npm)
        check_arb_diff_scope_api(npm)
        check_arb_diff_tree_api(npm)

    @groups.group
    def placement_api():
        check_arb_placement_api(npm)
        check_arb_place_conflict_api(npm)
        check_arb_place_prune_api(npm)
        check_arb_place_api(npm)
        check_arb_signals_api(npm)
        check_arb_packument_cache_api(npm)
        check_arb_install_scripts_api(npm)
        check_arb_script_identity_api(npm)
        check_arb_script_policy_api(npm)
        check_arb_review_api(npm)
        check_arb_constructor_api(npm)
        check_arb_workspace_set_api(npm)
        check_arb_workspace_map_api(npm)
        check_arb_manifest_api(npm)
        check_arb_workspace_disk_api(npm)
        check_arb_virtual_edges_api(npm)
        check_arb_virtual_api(npm)
        check_arb_actual_paths_api(npm)
        check_arb_actual_api(npm)

    @groups.group
    def ideal_api():
        check_arb_install_checks_api(npm)
        check_arb_ideal_settings_api(npm)
        check_arb_ideal_checks_api(npm)
        check_arb_ideal_finish_api(npm)
        check_arb_ideal_extensions_api(npm)
        check_arb_ideal_queue_api(npm)
        check_arb_ideal_init_api(npm)
        check_arb_ideal_flags_api(npm)
        check_arb_ideal_problems_api(npm)
        check_arb_ideal_updates_api(npm)
        check_arb_ideal_add_api(npm)
        check_arb_ideal_report_api(npm)
        check_arb_ideal_requests_api(npm)
        check_arb_ideal_tasks_api(npm)
        check_arb_ideal_inflate_api(npm)
        check_arb_ideal_manifest_api(npm)
        check_arb_ideal_candidate_api(npm)
        check_arb_ideal_edge_api(npm)
        check_arb_ideal_peers_api(npm)
        check_arb_ideal_placement_api(npm)
        check_arb_ideal_links_api(npm)
        check_arb_ideal_build_api(npm)
        check_arb_ideal_fetch_api(npm)
        check_arb_ideal_extract_api(npm)
        check_arb_ideal_entry_api(npm)

    @groups.group
    def rebuild_api():
        check_arb_rebuild_scope_api(npm)
        check_arb_rebuild_set_api(npm)
        check_arb_rebuild_queue_api(npm)
        check_arb_bin_check_api(npm)
        check_arb_bin_file_api(npm)
        check_arb_bin_links_api(npm)
        check_arb_reify_failure_api(npm)
        check_arb_rebuild_script_api(npm)
        check_arb_rebuild_entry_api(npm)
        check_arb_isolated_graph_api(npm)
        check_arb_isolated_key_api(npm)
        check_arb_isolated_tree_api(npm)
        check_arb_reify_trees_api(npm)
        check_arb_reify_linked_api(npm)
        check_arb_reify_finish_api(npm)
        check_arb_reify_save_api(npm)
        check_arb_reify_retire_api(npm)
        check_arb_reify_path_api(npm)
        check_arb_reify_sparse_api(npm)
        check_arb_reify_link_api(npm)
        check_arb_reify_patch_api(npm)
        check_arb_reify_contents_api(npm)
        check_arb_reify_extract_api(npm)
        check_arb_reify_node_api(npm)
        check_arb_reify_unpack_api(npm)
        check_arb_reify_bundles_api(npm)
        check_arb_reify_restore_api(npm)
        check_arb_reify_build_api(npm)

    @groups.group
    def reify_api():
        check_arb_reify_trash_api(npm)
        check_arb_reify_sweep_api(npm)
        check_arb_reify_packages_api(npm)
        check_arb_report_inventory_api(npm)
        check_arb_reify_entry_api(npm)
        check_arb_report_request_api(npm)
        check_arb_report_item_api(npm)
        check_arb_report_choice_api(npm)
        check_arb_report_graph_api(npm)
        check_arb_report_range_api(npm)
        check_arb_report_cache_api(npm)
        check_arb_report_calculator_api(npm)
        check_arb_report_load_api(npm)
        check_arb_reify_public_api(npm)
        check_arb_lock_string_api(npm)
        check_arb_prune_api(npm)
        check_arb_dedupe_api(npm)
        check_arb_audit_api(npm)
        check_arb_sweep_owner_api(npm)
        check_arb_ideal_session_api(npm)
        check_arb_reify_session_api(npm)
        check_arb_ideal_missing_api(npm)
        check_arb_reify_global_api(npm)
        check_arb_global_bin_api(npm)
        check_arb_ideal_locator_api(npm)
        check_arb_ideal_damaged_api(npm)

    @groups.group
    def exec_api():
        check_exec_lookup_api(npm)
        check_exec_review_api(npm)
        check_exec_run_api(npm)
        check_exec_live_api(npm)
        check_exec_lock_api(npm)
        check_exec_actual_api(npm)
        check_exec_discover_api(npm)
        check_exec_cache_api(npm)
        check_exec_manifest_api(npm)
        check_exec_channel_api(npm)
        check_exec_solve_api(npm)
        check_exec_reify_api(npm)
        check_exec_calls_api(npm)
        check_exec_pure_api(npm)
        check_exec_entry_api(npm)
        check_exec_git_api(npm)

    @groups.group
    def workspace_tap():
        subprocess.run([sys.executable, ROOT / "scripts/api_tap.py", "libnpmfund", "libnpmorg", "libnpmteam",
                        "libnpmaccess", "libnpmsearch", "libnpmversion", "libnpmpack", "libnpmdiff",
                        "libnpmpublish", "libnpmexec", "config"], cwd=ROOT, check=True)

    @groups.group
    def arborist_tap():
        subprocess.run([sys.executable, ROOT / "scripts/api_arb_tap.py"], cwd=ROOT, check=True)

    @groups.group
    def arborist_commands():
        check_arborist_options(npm, env)
        check_arborist_cli(npm)
        check_yarn_trees(npm)
        check_arborist_queries(npm, env)
        check_arborist_ideal(npm)
        check_arborist_events(npm)
        check_fetch_log(npm)
        check_arborist_reify(npm)
        check_arborist_registry(npm)
        check_arborist_integrity(npm)
        check_arborist_policy(npm)
        check_arborist_hooks(npm)
        check_arborist_rejections(npm)
        check_arborist_timing(npm)
        check_arborist_retirement(npm)
        check_arborist_quick(npm)
        check_arborist_parallel(npm)
        check_arborist_advisories(npm)
        check_arborist_diagnostics(npm)
        check_arborist_audit(npm)
        check_arborist_fix(npm)
        check_arborist_reaudit(npm)
        check_arborist_picker(npm)
        check_arborist_labels(npm)
        check_arborist_overlap(npm)
        check_arborist_repair_errors(npm)
        check_arborist_errors(npm)

    @groups.group
    def data():
        check_workspace_api(npm, env)
        check_interpolation(npm, env, BIN / "dataProbe")
        check_ascii_order(npm, env, BIN / "dataProbe")
        check_json(npm, env, BIN / "dataProbe")
        check_manifest_numbers(npm, env, BIN / "dataProbe")
        check_ini(npm, env, BIN / "dataProbe")
        check_json_errors(npm, env, BIN / "dataProbe")
        check_error_context(npm, env, BIN / "dataProbe")
        check_error_messages(npm, BIN / "dataProbe", isolated_env)
        check_inspect(npm, env, BIN / "dataProbe")
        check_query(npm, env, BIN / "dataProbe")
        check_versions(npm, env, BIN / "dataProbe")
        check_increment(npm, env, BIN / "dataProbe")
        check_coerce(npm, env, BIN / "dataProbe")
        check_ranges(npm, env, BIN / "dataProbe")
        check_relations(npm, env, BIN / "dataProbe")
        check_names_data(npm)
        check_registry(npm, env, BIN / "dataProbe")
        check_specs(npm, env, BIN / "dataProbe")
        check_normalize(npm, env, BIN / "dataProbe")
        check_license_data(npm)
        check_licenses(npm, env, BIN / "dataProbe")
        check_create(npm, env, BIN / "dataProbe")
        check_npx(npm, env, BIN / "dataProbe")
        check_exec_command(npm, env, BIN / "dataProbe")

    @groups.group
    def lock_data():
        check_ci_info(npm, env, BIN / "dataProbe")
        check_lock(npm, env, BIN / "dataProbe")
        check_hidden(npm, env, BIN / "dataProbe")
        check_save(npm, env, BIN / "dataProbe")
        check_declarations(npm, env, BIN / "dataProbe")
        check_validity(npm, env, BIN / "dataProbe")
        check_tree(npm, env, BIN / "dataProbe")
        check_slot_names(npm, env, BIN / "dataProbe", DECLARATION_ORACLE, GRAPH_ORACLE)
        check_replacements(npm, env, BIN / "dataProbe", GRAPH_ORACLE)
        check_flags(npm, env, BIN / "dataProbe")
        check_overrides(npm, env, BIN / "dataProbe")
        check_override_sets(npm, env, BIN / "dataProbe")
        check_placement(npm, env, BIN / "dataProbe")
        check_place(npm, env, BIN / "dataProbe")
        check_requirements(npm, env, BIN / "dataProbe")
        check_ideal(npm, env, BIN / "dataProbe")
        check_alias_tree(npm, env, BIN / "dataProbe")
        check_displaced_trees(npm, env, BIN / "dataProbe")
        check_inherited_trees(npm, env, BIN / "dataProbe")
        check_before_edit_trees(npm, env, BIN / "dataProbe")
        check_fallback_trees(npm, env, BIN / "dataProbe")
        check_alias_peers(npm, env, BIN / "dataProbe")
        check_slot_tree(npm, env, BIN / "dataProbe")
        check_shadow_tree(npm, env, BIN / "dataProbe")
        check_disk(npm, env, BIN / "dataProbe")
        check_extensions(npm, env, BIN / "dataProbe")
        check_transform(npm, env, BIN / "dataProbe")
        check_patch_selectors(npm, env, BIN / "dataProbe")
        check_yarn(npm, env, BIN / "dataProbe")
        check_ci(npm, env, BIN / "dataProbe")
        check_install_diff(npm, env, BIN / "dataProbe")
        check_isolated(npm, env, BIN / "dataProbe")
        check_registry_source(npm, env, BIN / "dataProbe")
        check_patch_apply(npm, env, BIN / "dataProbe")
        check_patch_create(npm, env, BIN / "dataProbe")
        check_lock_tree(npm, env, BIN / "dataProbe")
        check_install_output(npm, env, BIN / "dataProbe")
        check_solve(npm, BIN / "dataProbe", isolated_env)
        check_dependencies(npm, env, BIN / "dataProbe")
        check_selectors(npm, env, BIN / "dataProbe")

    @groups.group
    def archive_data():
        check_platform(npm, env, BIN / "dataProbe")
        check_pick(npm, env, BIN / "dataProbe")
        check_manifests(npm, env, BIN / "dataProbe")
        check_archive(npm, env, BIN / "dataProbe")
        check_contents(npm, env, BIN / "dataProbe")
        check_archive_rejections(npm, env, BIN / "dataProbe")
        check_gzip(npm, env, BIN / "dataProbe")
        check_integrity(npm, env, BIN / "dataProbe")
        check_cache(npm, env, BIN / "dataProbe")
        check_virtual(npm, env, BIN / "dataProbe")
        check_actual(npm, env, BIN / "dataProbe")
        check_installed(npm, env, BIN / "dataProbe")
        check_ancestors(npm, env, BIN / "dataProbe")
        check_sources(npm, env, BIN / "dataProbe")
        check_suggest(npm, env, BIN / "dataProbe")

    @groups.group
    def workspace_data():
        check_selection(npm, env, BIN / "dataProbe")
        check_workspace_virtual(npm, env, BIN / "dataProbe")
        check_workspace_disk(npm, env, BIN / "dataProbe")
        check_cases("Workspace disk patterns", workspace_disk_cases(), npm, BIN / "vnpm", isolated_env)
        check_cases("Workspace collation", workspace_locale_cases(), npm, BIN / "vnpm", isolated_env)
        check_cases("Workspace sibling order", list(workspace_sibling_cases()), npm, BIN / "vnpm", isolated_env)
        check_cases("Workspace directory links", list(workspace_link_cases()), npm, BIN / "vnpm", isolated_env)
        check_workspace_filters(npm, env, BIN / "dataProbe")
        check_cases("Workspace filters", workspace_filter_cases(), npm, BIN / "vnpm", isolated_env)
        check_cases("Workspace metadata errors", workspace_errors(), npm, BIN / "vnpm", isolated_env)
        check_cases("Workspace names", workspace_names(), npm, BIN / "vnpm", isolated_env)
        check_workspace_keys(npm, env, BIN / "dataProbe")
        check_cases("Workspace typed keys", workspace_key_cases(), npm, BIN / "vnpm", isolated_env)

    @groups.group
    def early_cli():
        version = json.loads((npm / "package.json").read_text())["version"]
        cli = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
        for flag in ("-v", "--version"):
            expected = run_version(base / f"npm-{flag}", [*cli, flag])
            actual = run_version(base / f"vnpm-{flag}", [BIN / "vnpm", flag])
            if expected != (0, f"{version}\n".encode(), b"") or actual != expected:
                raise SystemExit(f"{flag}: npm={expected!r}, vnpm={actual!r}")
            print(f"{flag} matches npm {version} (exit, stdout, stderr, empty cache).")
        version_args = [
            ["install", "--version"], ["--version", "--versions"], ["--version", "--json"],
            ["--prefix", "dir", "-v"], ["-gv"], ["--no-version=false"],
            ["-v", "--unknown"], ["--ver"], ["-ws"], ["-v", "--bef", "2022-01-01"],
        ]
        for i, args in enumerate(version_args):
            expected = run_version(base / f"npm-{i}", [*cli, *args])
            actual = run_version(base / f"vnpm-{i}", [BIN / "vnpm", *args])
            if expected != actual:
                raise SystemExit(f"{args}: npm={expected!r}, vnpm={actual!r}")
        print(f"{len(version_args)} early-exit and argument error cases match.")
        # The JSON configuration and the help footer expose the install root.
        # Use identical layouts and keep the original build-path cases as well.
        shutil.copy2(BIN / "vnpm", local_bin)
        check_error_cli(npm, local_bin, isolated_env)
        check_cases("prefix / root", path_cases(), npm, local_bin, isolated_env)
        check_cases("prefix / root (build)", build_path_cases(), npm, BIN / "vnpm", isolated_env)
        check_cases("Workspace detection", discovery_cases(), npm, BIN / "vnpm", isolated_env)
        spellings = list(slot_cli())
        if len(spellings) != 384:
            raise AssertionError(("slot CLI coverage", len(spellings)))
        check_cases("Graph name spellings", spellings, npm, local_bin, isolated_env)
        replacements = list(duplicate_slots())
        if len(replacements) != 384:
            raise AssertionError(("replacement CLI coverage", len(replacements)))
        check_cases("Graph child replacement", replacements, npm, local_bin, isolated_env)
        check_cases("Workspace spellings", list(workspace_name_cases()), npm, local_bin, isolated_env)
        check_data(npm, env)
        check_manual_snapshots(npm, env)
        check_update_notifier(npm, env)
        check_exit_handler(npm, local_bin, isolated_env)
        check_defaults(npm, env)
        check_catalog(npm, env)
        check_vendors(npm)
        check_env(npm, env, BIN / "dataProbe")
        check_spinner(npm, env, BIN / "dataProbe")
        # config edit writes the absolute node-gyp default into the template.
        # The editor must see both binaries under the same installation root.
        check_progress(npm, local_bin, isolated_env)
        check_dependency_config(npm, local_bin, isolated_env)
        check_dependency_environment(npm, local_bin, isolated_env)
        check_package_environment(npm, local_bin, isolated_env)
        check_package_boundaries(npm, local_bin, isolated_env)
        check_export_order(npm, local_bin, isolated_env)
        check_agent_sources(npm, local_bin, isolated_env)
        check_environment_scale(npm, local_bin, isolated_env)
        check_projection(npm, env, local_bin)
        check_config_names(npm, env, local_bin)
        check_config_terminals(npm, local_bin, isolated_env)
        check_registry_colors(npm, BIN / "vnpm", isolated_env)
        check_preview_colors(npm, BIN / "vnpm", isolated_env)
        check_script_data(npm, env, BIN / "dataProbe")
        check_allow_scripts(npm, env, BIN / "dataProbe")
        check_approval_writer(npm, env, BIN / "dataProbe")
        check_install_events(npm, env, BIN / "dataProbe")
        check_launchers(npm)
        shutil.copy2(BIN / "vnpx", npm / "bin/vnpx")
        if verify_projects(npm, local_bin.parent, base) != 13:
            raise AssertionError("incomplete development workspace tests")
        check_ini_limits(npm, local_bin, isolated_env)
        check_config_documents(npm, local_bin, isolated_env)
        check_cases("Locale-sensitive help", list(launcher_help_cases()), npm, local_bin, isolated_env)

    @groups.cli
    def matrix():
        check_matrix(npm, env, local_bin)

    @groups.cli
    def install():
        check_install_cli(npm, local_bin, isolated_env)
        check_reify(npm, local_bin, isolated_env)
        check_links(npm, local_bin, isolated_env)
        check_extract(npm, local_bin, isolated_env)
        check_bin_links(npm, local_bin, isolated_env)
        check_sibling_bins(npm, local_bin, isolated_env)
        check_rebuild(npm, local_bin, isolated_env)
        check_rebuild_scripts(npm, local_bin, isolated_env)
        check_root_lifecycle(npm, local_bin, isolated_env)
        check_install_orphans(npm, local_bin, isolated_env)
        check_install_aliases(npm, local_bin, isolated_env)
        check_alias_install(npm, local_bin, isolated_env)
        check_shadow_install(npm, local_bin, isolated_env)
        check_tree_commands(npm, local_bin, isolated_env)
        check_tree_mutations(npm, local_bin, isolated_env)
        check_tree_paths(npm, local_bin, isolated_env)
        check_tree_links(npm, local_bin, isolated_env)
        check_install_native(npm, local_bin, isolated_env)

    @groups.cli
    def ci():
        check_ci_orphans(npm, local_bin, isolated_env)
        check_ci_sequences(npm, local_bin, isolated_env)
        check_dependency_scripts(npm, local_bin, isolated_env)
        check_script_options(npm, local_bin, isolated_env)
        check_script_review(npm, local_bin, isolated_env)
        check_linked_scripts(npm, local_bin, isolated_env)
        check_retention(npm, local_bin, isolated_env)
        check_install_registry(npm, local_bin, isolated_env)
        check_install_versions(npm, local_bin, isolated_env)
        check_override_install(npm, local_bin, isolated_env)
        check_registry_duplicates(npm, local_bin, isolated_env)
        check_document_eviction(npm, local_bin, isolated_env)
        check_peer_optional_install(npm, local_bin, isolated_env)
        check_displaced_install(npm, local_bin, isolated_env)
        check_inherited_install(npm, local_bin, isolated_env)
        check_before_edit_install(npm, local_bin, isolated_env)
        check_fallback_install(npm, local_bin, isolated_env)
        check_prefetch(npm, local_bin)
        check_install_order(npm, local_bin, isolated_env)
        check_manifest_order(npm, local_bin, isolated_env)
        check_save_ranges(npm, local_bin, isolated_env)
        check_missing_add(npm, local_bin, isolated_env)
        check_hidden_transplant(npm, local_bin, isolated_env)
        check_registry_locked(npm, local_bin, isolated_env)
        check_registry_recovery(npm, local_bin, isolated_env)
        check_legacy_registry(npm, local_bin, isolated_env)
        check_workspace_aliases(npm, local_bin, isolated_env)
        check_lock_order(npm, local_bin, isolated_env)
        check_local_dedupe(npm, local_bin, isolated_env)
        check_yarn_order(npm, local_bin, isolated_env)

    @groups.cli
    def global_install():
        check_install_patch(npm, local_bin, isolated_env)
        check_install_global(npm, local_bin, isolated_env)
        check_builtin(npm, local_bin, isolated_env)
        check_workloads(npm, local_bin, isolated_env)
        check_nested_install(npm, local_bin, isolated_env)
        check_nested_registry(npm, local_bin)
        check_peer_reports(npm, local_bin)
        check_peer_errors(npm, local_bin)
        check_peer_scope(npm, env, local_bin)
        check_install_linked(npm, local_bin, isolated_env)
        check_linked_workspaces(npm, local_bin, isolated_env)
        check_install_bundles(npm, local_bin, isolated_env)
        check_link(npm, local_bin, isolated_env)
        check_link_scripts(npm, local_bin, isolated_env)

    @groups.cli
    def patches():
        check_patch_catalog(npm, local_bin, isolated_env)
        check_patch_add(npm, local_bin, isolated_env)
        check_patch_commit(npm, local_bin, isolated_env)
        check_patch_cycle(npm, local_bin, isolated_env)
        check_patch_rollback(npm, local_bin, isolated_env)
        check_patch_update(npm, local_bin, isolated_env)

    @groups.cli
    def help_and_completion():
        doctor_tls = worker.submit(check_doctor_versions, npm, local_bin, isolated_env)
        git_source = worker.submit(check_git_source, npm, env, local_bin, isolated_env)
        docs = metadata(npm, env)["docs"]
        check_cases("Usage", usage_cases(docs), npm, local_bin, isolated_env)
        check_cases("Startup directories", list(startup_directories()), npm, local_bin, isolated_env)
        check_cases("Unknown commands", unknown_cases(), npm, local_bin, isolated_env)
        check_search(npm, env, local_bin, isolated_env)
        check_manual(npm, local_bin, isolated_env)
        check_viewer_terminals(npm, local_bin, isolated_env)
        check_completion(npm, local_bin, isolated_env)
        check_completion_pipe(npm, local_bin, isolated_env)
        check_release_completion(npm, local_bin, isolated_env)
        check_completion_fields(npm, local_bin, isolated_env)
        check_trace(npm, local_bin, isolated_env)
        check_display_output(npm, env)
        check_log_numbers(npm, env, BIN / 'dataProbe')
        check_limits(npm, local_bin)
        doctor_tls.result()
        git_source.result()

    @groups.cli
    def configuration():
        check_cases("Config reads", read_cases(npm, env), npm, local_bin, isolated_env)
        check_cases("Local address sources", list(local_address_cases()), npm, local_bin, isolated_env)
        check_no_addresses(npm, local_bin, env)
        check_cases("Configuration interpolation", list(interpolation_cases()), npm, local_bin, isolated_env)
        check_cases("Config order", list(ordered_config_cases()), npm, local_bin, isolated_env)
        spellings = list(spelling_cases())
        if len(spellings) != 208:
            raise AssertionError(("environment key coverage", len(spellings)))
        check_cases("Environment key spellings", spellings, npm, local_bin, isolated_env)
        expanded = list(expanded_cases())
        if len(expanded) != 288:
            raise AssertionError(("expanded environment coverage", len(expanded)))
        check_cases("Expanded environment", expanded, npm, local_bin, isolated_env)
        check_cases("User agent inputs", list(agent_input_cases()), npm, local_bin, isolated_env)
        check_cases("Config writes", write_cases(), npm, local_bin, isolated_env)
        check_cases("Trimmed configuration writes", list(trimmed_writes()), npm, local_bin, isolated_env)
        check_cases("Typed config writes", typed_writes(), npm, local_bin, isolated_env)
        check_cases("Config auth", auth_cases(), npm, local_bin, isolated_env)
        check_cases("Config editor", editor_cases(), npm, local_bin, isolated_env)
        check_cases("Editor arguments", list(editor_words()), npm, local_bin, isolated_env)
        check_cases("Config masks", list(mask_cases()), npm, local_bin, isolated_env)
        check_cases("Config numbers", list(numeric_config_cases()), npm, local_bin, isolated_env)
        check_cases("Config dates", list(date_cases()), npm, local_bin, isolated_env)
        check_cases("Config URLs", list(url_config_cases()), npm, local_bin, isolated_env)
        check_cases("Negated flags", list(negated_commands()), npm, local_bin, isolated_env)
        check_cases("Config validation", validation_cases(npm, env), npm, local_bin, isolated_env)
        check_config_switches(npm, local_bin, isolated_env)
        check_quoted_numbers(npm, local_bin, isolated_env)
        check_config_sequences(npm, local_bin, isolated_env)

    @groups.cli
    def package_metadata():
        check_cases("pkg get", get_cases(), npm, local_bin, isolated_env)
        check_cases("pkg set and delete", edit_cases(), npm, local_bin, isolated_env)
        check_pkg_sequences(npm, local_bin, isolated_env)
        check_pkg_numbers(npm, local_bin, isolated_env)
        check_cases("Package dependency ordering", list(dependency_order_cases()), npm, local_bin, isolated_env)
        check_pkg_scale(npm, local_bin, isolated_env)
        check_cases("Package peer overlaps", list(overlap_cases()), npm, local_bin, isolated_env)
        check_cases("pkg fix", fix_cases(), npm, local_bin, isolated_env)
        check_cases("Installed listings", listing_cases(), npm, local_bin, isolated_env)
        check_lock_listings(npm, local_bin, isolated_env)
        check_cases("Graph overrides", list(override_cases()), npm, local_bin, isolated_env)
        check_cases("Explanations", list(explain_cases()), npm, local_bin, isolated_env)
        check_cases("Query", list(query_cli_cases()), npm, local_bin, isolated_env)
        unicode_queries = list(unicode_query_cases())
        if len(unicode_queries) != 240:
            raise AssertionError(("Unicode query coverage", len(unicode_queries)))
        check_cases("Unicode query", unicode_queries, npm, local_bin, isolated_env)

    @groups.cli
    def cache_and_doctor():
        check_cases("Cache listing", list(cache_cases(npm, env)), npm, local_bin, isolated_env)
        check_mutations(npm, env, local_bin, isolated_env)
        check_ping(npm, local_bin, isolated_env)
        check_doctor(npm, env, local_bin, isolated_env)

    @groups.cli
    def git_sources():
        check_complex_refs(npm, env, local_bin, isolated_env)
        check_git_checkout_matrix(npm, env, local_bin, isolated_env)
        check_git_install(npm, env, local_bin, isolated_env)
        check_git_install_remote(npm, env, local_bin, isolated_env)
        check_git_locked(npm, env, local_bin, isolated_env)
        check_git_attributes(npm, env, local_bin, isolated_env)
        check_git_remote(npm, env, local_bin, isolated_env)
        check_git_ssh(npm, env, local_bin, isolated_env)
        check_git_retry(npm, env, local_bin, isolated_env)
        check_git_modules(npm, env, local_bin, isolated_env)
        check_git_prepare(npm, env, local_bin, isolated_env)
        check_git_bins(npm, env, local_bin, isolated_env)
        check_git_hosted(npm, env, local_bin)

    @groups.cli
    def requests():
        check_fetch(npm, BIN / "dataProbe")
        check_package_read(BIN / "dataProbe")
        check_submit(npm, BIN / "dataProbe")
        check_publish(npm, env, BIN / "dataProbe")
        check_provenance(npm, env, BIN / "dataProbe")
        check_attestation_options(npm, env)
        check_sigstore(npm, BIN / "dataProbe")
        check_publish_manifest(npm, env, BIN / "dataProbe")
        check_display(npm, env, BIN / "dataProbe")
        token_data(npm, env, BIN / "dataProbe")
        check_qr(npm, env, BIN / "dataProbe")
        check_audit_report(npm, env, BIN / "dataProbe")
        check_signatures(npm, env, BIN / "dataProbe")
        check_registry_signature(npm, env, BIN / "dataProbe")
        check_urls(npm, env, BIN / "dataProbe")
        check_advisory(npm, env, BIN / "dataProbe")

    @groups.cli
    def registry_queries():
        check_cases("Local view", list(local_view_cases()), npm, local_bin, isolated_env)
        check_registry_cases("view", list(view_cases()), npm, local_bin, isolated_env)
        check_patterns(npm, env, BIN / "dataProbe")
        check_cases("Offline search", local_search_cases(), npm, local_bin, isolated_env)
        check_registry_cases("search", list(search_cases()), npm, local_bin, isolated_env)
        check_registry_cases("outdated", list(outdated_cases()), npm, local_bin, isolated_env)
        check_outdated_snapshots(npm, local_bin, isolated_env)
        check_registry_cases("fund", list(registry_funding_cases()), npm, local_bin, isolated_env)
        check_registry_cases("query updates", list(query_update_cases()), npm, local_bin, isolated_env)
        check_registry_cases("tarball", list(tarball_cases()), npm, local_bin, isolated_env)

    @groups.cli
    def archive_diff():
        check_registry_cases("diff_cli", list(diff_cases()), npm, local_bin, isolated_env)
        check_integrity_boundary(npm, local_bin, isolated_env)
        check_roundtrips(npm, local_bin, isolated_env)
        check_registry_cases("credentials", list(credential_cases()), npm, local_bin, isolated_env)
        check_boundaries(npm, local_bin, isolated_env)
        check_path_boundary(npm, local_bin, isolated_env)
        check_binary_data(npm)
        check_patches(npm, env, BIN / "dataProbe")
        check_utf8(npm, env, BIN / "dataProbe")
        check_diff_files(npm, env, BIN / "dataProbe")

    @groups.cli
    def pack():
        check_packlist(npm, env, BIN / "dataProbe")
        check_pack_patterns(npm, env, local_bin, isolated_env)
        check_pack(npm, local_bin, isolated_env)
        check_pack_registry(npm, env, local_bin, isolated_env)
        check_pack_cycle(npm, local_bin, isolated_env)
        check_deprecate(npm, local_bin, isolated_env)
        check_dist_tag(npm, local_bin, isolated_env)
        check_oidc(npm, local_bin, isolated_env)

    @groups.cli
    def publish():
        check_publish_cli(npm, local_bin, isolated_env)
        check_publish_sources(npm, local_bin, isolated_env)
        check_publish_provenance(npm, local_bin, isolated_env)
        check_attestation_services(npm, local_bin, isolated_env)
        check_attestation_files(npm, local_bin, isolated_env)
        check_publish_diagnostics(npm, local_bin, isolated_env)
        check_unpublish(npm, local_bin, isolated_env)
        check_stage(npm, local_bin, isolated_env)
        check_stage_download(npm, local_bin, isolated_env)

    @groups.cli
    def accounts():
        check_whoami(npm, local_bin, isolated_env)
        check_logout(npm, local_bin, isolated_env)
        check_membership(npm, local_bin, isolated_env)
        check_access(npm, local_bin, isolated_env)
        check_owner(npm, local_bin, isolated_env)
        check_trust(npm, local_bin, isolated_env)
        check_mfa(npm, local_bin, isolated_env)
        check_login(npm, local_bin, isolated_env)
        check_user_prompts(npm, local_bin, isolated_env, BIN / "dataProbe")
        check_web_mfa(npm, local_bin, isolated_env)
        check_token(npm, local_bin, isolated_env)
        check_profile(npm, local_bin, isolated_env)
        check_two_factor(npm, local_bin, isolated_env)

    @groups.cli
    def audit():
        check_audit_bulk(npm, local_bin, isolated_env)
        check_audit_error(npm, env, BIN / "dataProbe")
        check_audit_cli(npm, local_bin, isolated_env)
        check_quick_audit(npm, local_bin, isolated_env)
        check_audit_fix(npm, local_bin, isolated_env)
        check_query_vuln(npm, local_bin, isolated_env)
        check_audit_signatures(npm, local_bin, isolated_env)
        check_package_url(npm, local_bin, isolated_env)
        check_stage_cycle(npm, local_bin, isolated_env)

    @groups.cli
    def extensions():
        check_bundles(npm, env, BIN / "dataProbe")
        check_registry_cases("bundles", list(bundle_cases()), npm, local_bin, isolated_env)
        check_cases("Project extensions", extension_cases(), npm, local_bin, isolated_env)
        check_transform_cli(npm, local_bin, isolated_env)
        check_module_install(npm, local_bin, isolated_env)
        check_module_cycle(npm, local_bin, isolated_env)
        check_proxy_rules(npm, env, BIN / "dataProbe")
        check_proxy_cli(npm, local_bin, isolated_env)
        check_tls(npm, local_bin, isolated_env)
        check_sbom(npm, local_bin, isolated_env)
        check_cases("Funding", funding_cases(), npm, local_bin, isolated_env)
        check_cases("Classic init", init_cases(), npm, local_bin, isolated_env)
        check_cases("Workspace init", workspace_init_cases(), npm, local_bin, isolated_env)
        check_workspace_update(npm, local_bin, isolated_env)

    @groups.cli
    def scripts_and_exec():
        check_implicit_scripts(npm, local_bin, isolated_env)
        check_prepare(npm, local_bin, isolated_env)
        check_browse(npm, local_bin, isolated_env)
        check_exec(npm, local_bin, isolated_env)
        check_exec_order(npm, local_bin, isolated_env)
        check_exec_sources(npm, local_bin, isolated_env)
        check_exec_pins(npm, local_bin)
        check_exec_owners(npm, local_bin, isolated_env)
        check_exec_tty(npm, local_bin, isolated_env)
        check_exec_lock(npm, local_bin, isolated_env)

    @groups.cli
    def run_and_version():
        check_run(npm, local_bin, isolated_env)
        check_dev_engines(npm, local_bin, isolated_env)
        check_signals(npm, local_bin, isolated_env)
        check_script_commands(npm, local_bin, isolated_env)
        check_prompt(npm, local_bin, isolated_env)
        check_custom_init(npm, local_bin, isolated_env)
        check_cases("Unsupported initializers", unsupported_initializers(), npm, local_bin, isolated_env)
        check_external_init(npm, local_bin, isolated_env)
        check_cases("Version listing", list_cases(), npm, local_bin, isolated_env)
        check_cases("Version changes", change_cases(), npm, local_bin, isolated_env)
        check_git(npm, local_bin, isolated_env)
        check_cases("Version lifecycle", version_hooks(), npm, local_bin, isolated_env)

    if _group is None:
        check_root_evidence()
        subprocess.run([sys.executable, ROOT / "scripts/check_proofs.py"], cwd=ROOT, check=True)
        subprocess.run(["lake", "build", "vnpm", "vnpx", "vnpm-prefix", "vnpm-arborist", "vnpm-api",
                        "vnpm-manual", "resolveProbe", "argvProbe", "dataProbe"], cwd=ROOT, check=True)

    with tempfile.TemporaryDirectory(prefix="vnpm-") as tmp, ThreadPoolExecutor(max_workers=1) as worker:
        base = Path(tmp)
        npm = base / "npm"
        export_reference(npm)
        env = isolated_env(base)
        local_bin = npm / "bin/vnpm"
        if _group is not None:
            groups.isolated(_group, npm)
            return
        writer_dir = base / "packaging"
        writer_dir.mkdir()
        writer = worker.submit(check_writer, npm, isolated_env(writer_dir), BIN / "dataProbe")
        if jobs == 1:
            groups.serial()
        else:
            differential_jobs.parallel(groups, jobs, npm)
        writer.result()
    subprocess.run([sys.executable, ROOT / "scripts/check_release.py"], cwd=ROOT, check=True)
    subprocess.run([sys.executable, ROOT / "scripts/check_release.py", "--with-workspaces"], cwd=ROOT, check=True)


if __name__ == "__main__":
    main(jobs=differential_jobs.jobs_option())
