"""Pack library stages against the isolated pinned JavaScript library."""

import json

from check_api_registry import private_api_check
from check_audit_signatures import fixture
from reference import BIN
import signed_repository as tuf
from sigstore_runtime import install


def check_pack_source(npm):
    private_api_check(npm, "pack-source", "pack-source.jsonl",
                      {"direct": 707, "failed": 176, "archives": 110, "protection": 8})


def check_pack_tree(npm):
    private_api_check(npm, "pack-tree", "pack-tree.jsonl",
                      {"direct": 60, "archives": 60, "protection": 10})


def check_pack_entry(npm):
    private_api_check(npm, "pack-entry", "entry.jsonl",
                      {"direct": 246, "failed": 37, "writes": 33, "protection": 6})


def check_pack_store(npm):
    private_api_check(npm, "pack-store", "store.jsonl",
                      {"direct": 125, "failed": 63, "cross": 40, "protection": 26})


def check_pack_directory(npm):
    private_api_check(npm, "pack-live", "directory.jsonl",
                      {"direct": 251, "failed": 75, "writes": 43, "caches": 4, "protection": 2})


def check_pack_file(npm):
    private_api_check(npm, "pack-file", "file.jsonl", {"direct": 339, "failed": 120, "writes": 33,
                                                     "contrasts": 36, "protection": 8, "drained": 128})


def check_pack_digest(npm):
    private_api_check(npm, "pack-digest", "digest.jsonl",
                      {"direct": 688, "failed": 316, "protection": 6})


def check_pack_remote(npm):
    private_api_check(npm, "pack-remote", "remote.jsonl",
                      {"direct": 314, "failed": 72, "contrasts": 12, "protection": 9})


def check_pack_download(npm):
    private_api_check(npm, "pack-download", "download.jsonl",
                      {"direct": 234, "failed": 48, "writes": 57, "cross": 12, "contrasts": 8, "protection": 2})


def check_packument(npm):
    private_api_check(npm, "packument", "packument.jsonl",
                      {"direct": 347, "failed": 90, "cross": 16, "contrasts": 2, "protection": 10})


def check_pack_pick(npm):
    private_api_check(npm, "pack-pick", "pick.jsonl",
                      {"direct": 1148, "failed": 584, "copied": 86, "protection": 7})


def check_pack_claims(npm):
    private_api_check(npm, "pack-claims", "claims.jsonl",
                      {"direct": 353, "failed": 102, "verified": 251, "alternatives": 24, "protection": 57})


def check_pack_metadata(npm):
    private_api_check(npm, "pack-metadata", "metadata.jsonl",
                      {"direct": 425, "failed": 5, "contrasts": 15, "protection": 29})


def check_api_pack_registry(npm):
    private_api_check(npm, "pack-registry", "registry.jsonl",
                      {"direct": 396, "failed": 78, "writes": 100, "cross": 8, "contrasts": 7, "protection": 4})


def check_pack_signatures(npm):
    private_api_check(npm, "pack-signatures", "signatures.jsonl",
                      {"direct": 184, "failed": 70, "signed": 90, "unsigned": 24, "contrasts": 4,
                       "protection": 24})


def attest_material(npm):
    install(npm, BIN.parent)
    repository = tuf.signed(npm, {"trusted_root.json": tuf.seed(npm, "trusted_root.json")})
    keys = json.loads(tuf.seed(npm, "registry.npmjs.org%2Fkeys.json"))["keys"]
    return {"repository": repository, "keys": keys,
            "dist": {name: fixture(npm, name) for name in ("sigstore", "tuf-js")}}


def check_pack_attestations(npm):
    private_api_check(npm, "pack-attestations", "attestations.jsonl",
                      {"direct": 88, "failed": 46, "verified": 38, "contrasts": 12, "protection": 18},
                      fixture=attest_material(npm))
