"""Compare in-memory tar decoding and package-json normalization, without extracting to disk."""

import base64
import gzip
import io
import json
import subprocess
import tarfile

from check_data import check_values


def tar_bytes(files, compressed=True, fmt=tarfile.PAX_FORMAT, links=None):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=fmt) as archive:
        for name, data in files.items():
            entry = tarfile.TarInfo(name)
            if data is None:
                entry.type = tarfile.DIRTYPE
                entry.mode = 0o755
                archive.addfile(entry)
            else:
                if isinstance(data, str):
                    data = data.encode()
                entry.mode = 0o755 if name.endswith(".sh") else 0o644
                entry.size = len(data)
                archive.addfile(entry, io.BytesIO(data))
        for name, target in (links or {}).items():
            entry = tarfile.TarInfo(name)
            entry.type = tarfile.SYMTYPE
            entry.linkname = target
            archive.addfile(entry)
    data = buf.getvalue()
    return gzip.compress(data, mtime=0) if compressed else data


def package_bytes(pkg=None, compressed=True, extra=None):
    if pkg is None:
        pkg = {"name": "p", "version": "1.0.0", "license": "MIT"}
    return tar_bytes({"package/package.json": json.dumps(pkg), **(extra or {})}, compressed)


def samples():
    for fmt in [tarfile.USTAR_FORMAT, tarfile.GNU_FORMAT, tarfile.PAX_FORMAT]:
        for compressed in [True, False]:
            long = "subfolder/" * 12 if fmt == tarfile.USTAR_FORMAT else "a" * 156
            for pkg in [None, {}, {"name": "pkg", "version": "2.0.0", "funding": "https://example.invalid/",
                                   "scripts": {"test": "do not run", "bad": 1}, "bin": "./cli.js"},
                        {"name": "@scope/p", "version": "1.0.0", "_metadata": "ignore", "overrides": {}},
                        {"name": "pkg", "version": "2.0.0", "dependencies": {"a": "1", "b": "2"},
                         "optionalDependencies": {"b": "*"}}]:
                files = {"pkg/": None, "pkg/lib/": None, "pkg/lib/test.sh": "echo harmless",
                         "pkg/中文": "内容", f"pkg/{long}x": bytes(range(256)) * 3, "pkg/empty": b""}
                if pkg is not None:
                    files["pkg/package.json"] = json.dumps(pkg)
                yield tar_bytes(files, compressed, fmt, {"pkg/link": "lib/test.sh"})
    for n in [0, 1, 3, 511, 512, 513, 1023, 1024, 1025, 8192, 65537]:
        yield package_bytes(extra={"package/lib/data": b"\x00" * n})


def encoded(data):
    return base64.b64encode(data).decode()


def check_archive(npm, env, binary):
    check_values(npm, env, binary, "archive", list(map(encoded, samples())), """
      const tar = require('tar')
      const Pkg = require('@npmcli/package-json')
      const read = bytes => new Promise((resolve, reject) => {
        let entries = [], manifest
        const reader = tar.t({noResume:true, strict:true, onReadEntry(entry) {
          const chunks = []
          entry.on('data', chunk => chunks.push(chunk))
          entry.on('end', () => {
            if (!['Directory','File'].includes(entry.type)) return
            const path = entry.path.split('/').slice(1).filter(Boolean).join('/')
            if (!path) return
            const contents = Buffer.concat(chunks)
            if (path === 'package.json') manifest = JSON.parse(contents)
            entries.push([path,entry.mode,entry.type==='Directory',contents.toString('base64')])
          })
        }})
        reader.on('error', reject)
        reader.on('end', () => resolve({entries, manifest}))
        reader.end(bytes)
      })
      Promise.all(inputs.map(async s => {
        const {entries,manifest} = await read(Buffer.from(s,'base64'))
        const pkg = manifest && (await new Pkg().fromContent(manifest).normalize()).content
        return [entries, JSON.stringify(pkg)]
      })).then(out => console.log(JSON.stringify(out)))
    """)


def check_archive_rejections(npm, env, binary):
    raw = package_bytes(compressed=False)
    bad = [b"", raw[:511], b"X" + raw[1:], raw[:600], raw[:1023],
           b"\x1f\x8b\x08\x00", gzip.compress(raw)[:-3]]
    expected = ["invalid tar header"] * 3 + ["truncated tar entry"] * 2 + ["invalid gzip stream"] * 2
    for name in ["/package/a", "../a", "package/../bad", "package/a/../../bad",
                 "package/C:/bad", "package/escape\\file", "package/" + "x"*160 + "/../bad"]:
        bad.append(tar_bytes({name: b"never written"}))
        expected.append("unsafe archive root" if name.startswith(("/", "..")) else "unsafe archive path")
    actual = json.loads(subprocess.check_output([binary, "archive"], cwd=npm, env=env, timeout=20,
                                                input=json.dumps(list(map(encoded, bad))).encode()))
    if actual != expected:
        raise AssertionError(f"archive rejections: expected {expected}, got {str(actual)[:840]}")
    print(f"Archive: {len(bad)} truncated, corrupt and unsafe inputs rejected.")
