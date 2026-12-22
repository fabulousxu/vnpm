"""Run the publication library against synthetic loopback registries."""

from check_api_registry import private_api_check
from check_archive import encoded, package_bytes, tar_bytes
from check_provenance import cases
import signed_repository as tuf


def check_withdraw_api(npm):
    private_api_check(npm, "withdraw", "withdraw.jsonl",
                      {"direct": 376, "protection": 21, "contrasts": 31})


def submission_fixtures():
    good = [package_bytes(extra={"package/index.js": bytes(range(256)) * n}) for n in (0, 1, 256)]
    good.append(package_bytes(compressed=False))
    refused = [
        ("EPRIVATE", package_bytes({"name": "p", "private": True})),
        ("EPRIVATE", package_bytes({"private": "yes", "packageExtensions": {}})),
        ("EPACKAGEEXTENSIONS", package_bytes({"packageExtensions": None})),
        ("EPACKAGEEXTENSIONS", package_bytes({"packageExtensions": {}})),
        ("TAR_BAD_ARCHIVE", tar_bytes({"package/package.json": "{", "x": "bad"})),
        ("TAR_BAD_ARCHIVE", tar_bytes({"package/package.json": "{}", "other/package.json": "{}"})),
        ("TAR_BAD_ARCHIVE", tar_bytes({"package/index.js": "missing"})),
        ("TAR_BAD_ARCHIVE", tar_bytes({"package/package.json": "{}", "package/../escape": "x"})),
        ("TAR_BAD_ARCHIVE", b""),
        ("TAR_BAD_ARCHIVE", b"\x1f\x8bbad"),
        ("TAR_BAD_ARCHIVE", b"opaque"),
    ]
    return {"good": list(map(encoded, good)), "refused": [(code, encoded(b)) for code, b in refused]}


def check_submission_api(npm):
    private_api_check(npm, "submission", "submission.jsonl",
                      {"direct": 378, "protection": 39, "contrasts": 36}, fixture=submission_fixtures())


def proof_fixtures(npm):
    records = [row for row in cases(npm) if "bundle" in row]
    repo = tuf.signed(npm, {"trusted_root.json": tuf.seed(npm, "trusted_root.json")})
    return {"records": records, "repository": repo}


def check_proof_api(npm):
    private_api_check(npm, "pub-proof", "pub-proof.jsonl",
                      {"direct": 104, "protection": 17}, fixture=proof_fixtures(npm))
    private_api_check(npm, "pub-files", "pub-files.jsonl",
                      {"direct": 192, "protection": 16, "contrasts": 16})


def ci_fixtures(npm):
    return [row for row in cases(npm) if "env" in row]


def check_ci_api(npm):
    private_api_check(npm, "pub-ci", "pub-ci.jsonl",
                      {"direct": 308, "protection": 42, "contrasts": 36}, fixture=ci_fixtures(npm))
