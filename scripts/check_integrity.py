"""SSRI checks over arbitrary bytes using the pinned implementation and native digest backend."""

import base64
import hashlib
import json

from check_data import check_values


def encode(data):
    return base64.b64encode(data).decode()


def sri(algorithm, data):
    digest = hashlib.new(algorithm, data).digest()
    return f"{algorithm}-{encode(digest)}"


def cases():
    for data in [b"", b"\x00", b"a", b"\x80\xff", b"abc", "汉字📦".encode(), bytes(range(256)),
                 b"package.json\x00" * 47]:
        for alg in ["sha512", "sha384", "sha256", "sha224", "sha1", "md5"]:
            good, bad = sri(alg, data), sri(alg, data + b"!")
            for expected in [good, bad, f"{good}?ref?test", f"{bad} {good}",
                             f"sha1-bad {good}", f"{good} sha512-bad",
                             f"  unknown-hash\n{good}\tsha256-bad {bad}?x"]:
                for size in [None, len(data) + 1]:
                    yield json.dumps(dict(data=encode(data), sri=expected, size="" if size is None else str(size)))
        for expected in ["", "?", "sha512-", "-", "bogus-token", "SHA256-a", "sha384-====",
                         "sha256-xy?", "sha1-xx?x sha256-foo sha1-xx?once", "sha1-X sha512-Y"]:
            yield json.dumps(dict(data=encode(data), sri=expected))
    blob = bytes(range(256)) * 513
    yield json.dumps(dict(data=encode(blob), sri=sri("sha512", blob)))


def check_integrity(npm, env, binary):
    check_values(npm, env, binary, "integrity", list(cases()), """
        const ssri = require('ssri')
        console.log(JSON.stringify(inputs.map(raw => {
          const {data, sri, size} = JSON.parse(raw)
          const bytes = Buffer.from(data, 'base64')
          const parsed = ssri.parse(sri)
          const info = [parsed && parsed.toString(), parsed && parsed.pickAlgorithm()]
          try {
            const h = ssri.checkData(bytes, sri, {error:true, size:size ? +size : undefined})
            return [...info,['ok', String(h),bytes.toString('hex')]]
          } catch (e) { return [...info,[e.code,e.message]] }
        })))
    """)
