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


def gzip_cases():
    """Exercise compressed and expanded boundaries independently, including concatenation."""
    import zlib

    def gz(b):
        return gzip.compress(b, mtime=0)

    for data in (b"", b"\x1f", b"\x1f\x00", b"\x1f\x8b", b"abc", bytes(range(256))):
        for n in (0, len(data), len(data) + 1, 10**32):
            yield n, data
    empty = gz(b"")
    ab = gz(b"ab")
    for size in (1024, 16383, 16384, 16385, 32768, 65535, 65536, 65537, 131072, 262144):
        data = gz(b"x" * size)
        for bound in (len(data) - 1, len(data), size - 1, size, size + 1):
            yield bound, data
        yield size, data + empty
        yield size, data + ab
        yield size, data + b"\0" * 12
        yield size * 2, data + data
    for suffix in (b"", b"\0", b"\0" * 65537, b"x", b"\x1f", b"\x1f\x8b",
                   b"\0z", b"\0" + ab, empty * 137 + ab, ab + b"!" * 512):
        yield 1 << 20, ab + suffix
    raw = bytes(range(256)) * 4
    yield 1 << 20, gzip.compress(raw, compresslevel=0, mtime=0)
    # FEXTRA, FNAME, FCOMMENT and FHCRC, including non-path-safe byte strings.
    header = ab[:3] + b"\x1e" + ab[4:10] + b"\x03\x00abc/../x\x00comment\x00"
    crc = (zlib.crc32(header) & 0xffff).to_bytes(2, "little")
    full = header + crc + ab[10:]
    yield 1 << 20, full
    for i in range(len(full)):
        yield 1 << 20, full[:i]
    for data in (ab, full):
        # Corrupt each header, payload and trailer byte separately.
        for i in range(2, len(data)):
            yield 1 << 20, data[:i] + bytes([data[i] ^ 1]) + data[i+1:]


def check_gzip(npm, env, binary):
    inputs, answers = [], []
    for limit, data in gzip_cases():
        inputs.append(f"{limit}:{encoded(data)}")
        if len(data) > limit:
            answers.append("archive exceeds input limit")
        elif data.startswith(b"\x1f\x8b"):
            # The original trusted backend, run on test bytes only. None of
            # these synthetic inputs can expand beyond 1 MiB.
            ref = subprocess.run(["/usr/bin/gzip", "-dc"], input=data, capture_output=True,
                                 env={}, cwd=npm, timeout=5)
            if ref.returncode not in (0, 1, 2):
                raise AssertionError((ref.returncode, ref.stderr))
            if len(ref.stdout) > limit:
                answers.append("archive exceeds expanded size limit")
            elif ref.returncode:
                answers.append("invalid gzip stream")
            else:
                answers.append([encoded(ref.stdout)])
        else:
            answers.append([encoded(data)])
    proc = subprocess.run([binary, "gunzip"], cwd=npm, env=env, timeout=40,
                          input=json.dumps(inputs).encode(), capture_output=True, check=True)
    if proc.stderr:
        raise AssertionError(proc.stderr)
    for i, (want, got) in enumerate(zip(answers, json.loads(proc.stdout), strict=True)):
        if want != got:
            raise AssertionError((i, inputs[i][:120], str(want)[:160], str(got)[:160]))
    print(f"Gzip: {len(inputs)} raw, bounded and corrupt streams match.")
