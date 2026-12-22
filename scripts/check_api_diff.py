"""Run the pinned libnpmdiff modules in a private network namespace."""

import gzip
import io
import json
import tarfile

from check_api_registry import private_api_check
from check_archive import encoded, tar_bytes
from check_diff_files import diff_file_inputs
from check_diff import patch_cases


def check_diff_format_api(npm):
    private_api_check(npm, "diff-format", "format.jsonl",
                      {"direct": 3431, "paths": 1338, "formats": 2066, "failed": 6, "protection": 11},
                      fixture=list(patch_cases()))


def archive_items(fmt, compress):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=fmt) as archive:
        members = [
            ("first/z", b"first", 0o644, tarfile.REGTYPE),
            ("second/a", b"\xff\n", 0o600, tarfile.REGTYPE),
            ("first/./b", b"", 0, tarfile.REGTYPE),
            ("top", b"single-component", 0o77, tarfile.REGTYPE),
            ("package/z", b"last\0", 0o6755, tarfile.REGTYPE),
            ("package/dir", b"", 0o755, tarfile.DIRTYPE),
            ("package/legacy", b"legacy", 0o444, tarfile.AREGTYPE),
            ("package/hard", b"", 0o644, tarfile.LNKTYPE),
            ("package/other", b"other", 0o644, tarfile.CONTTYPE),
            ("package/l", b"", 0o644, tarfile.SYMTYPE),
            ("package/中文", "🎁".encode(), 0o600, tarfile.REGTYPE),
        ]
        if fmt != tarfile.USTAR_FORMAT:
            members.append(("package/深/" + ("more/" * 48) + "end.md", b"long", 0o750, tarfile.REGTYPE))
        for name, data, mode, kind in members:
            entry = tarfile.TarInfo(name)
            entry.type = kind
            entry.mode = mode
            entry.size = len(data)
            if kind in (tarfile.LNKTYPE, tarfile.SYMTYPE):
                entry.linkname = "package/z"
            archive.addfile(entry, io.BytesIO(data))
    raw = buf.getvalue()
    return encoded(gzip.compress(raw, mtime=0) if compress else raw)


def check_diff_untar_api(npm):
    samples = [json.loads(line) for line in diff_file_inputs()]
    inputs = [archive_items(fmt, compress) for fmt in
              (tarfile.USTAR_FORMAT, tarfile.GNU_FORMAT, tarfile.PAX_FORMAT) for compress in (True, False)]
    other = encoded(tar_bytes({"package/z": b"peer", "package/empty": b""}))
    invalid = [encoded(tar_bytes({name: b"reject"}, False)) for name in
               ("package/../outside", "/package/x", "package//x", "package/b\\x", "package/x:y")]
    invalid += [encoded(b""), encoded(b"bad"), encoded(b"\x1f\x8bbroken"),
                encoded(tar_bytes({"package/x": "x"}, False)[:513])]
    private_api_check(npm, "diff-untar", "untar.jsonl",
                      {"direct": 309, "standard": 212, "variants": 96, "protection": 13},
                      fixture={"samples": samples, "inputs": inputs, "peer": other, "invalid": invalid})


def check_diff_installed_api(npm):
    private_api_check(npm, "diff-installed", "installed.jsonl",
                      {"direct": 114, "archives": 66, "failures": 12, "contrasts": 12, "protection": 8})


def check_diff_fetch_api(npm):
    private_api_check(npm, "diff-fetch", "fetch.jsonl",
                      {"direct": 139, "failed": 52, "hooks": 26, "contrasts": 6, "protection": 11})


def check_diff_pair_api(npm):
    private_api_check(npm, "diff-pair", "pair.jsonl",
                      {"direct": 201, "failed": 28, "prepared": 20, "contrasts": 3, "protection": 10})


def check_diff_buffer_api(npm):
    private_api_check(npm, "diff-buffer", "buffer.jsonl",
                      {"direct": 672, "failed": 234, "protection": 4})
