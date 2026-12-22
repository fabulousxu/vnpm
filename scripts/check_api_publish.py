"""Run the publication library against synthetic loopback registries."""

from check_api_registry import private_api_check
from check_archive import encoded, package_bytes, tar_bytes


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
