"""Interoperability of index-v5, content-v2, tombstones and content verification."""

import base64
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import snapshot


ORACLE = """
const cache = require('cacache')
const commands = JSON.parse(require('node:fs').readFileSync(0,'utf8'))
async function execute(raw) {
  const {root, op, key, time, metadata, data} = JSON.parse(raw)
  if (op === 'put') return String(await cache.put(root,key,Buffer.from(data,'base64'),{time, metadata}))
  if (op === 'forget') { await cache.rm.entry(root,key,{time}); return null }
  if (op === 'ls') return Object.keys(await cache.ls(root)).sort()
  if (op !== 'get') throw new Error('unknown operation')
  try {
    const {integrity,time,size,metadata} = await cache.get.info(root,key) || {}
    const value = await cache.get(root,key)
    return [JSON.stringify({key,integrity,time,size,metadata}),value.data.toString('base64')]
  } catch (e) { return ['error',e.code] }
}
;(async () => {
  const result = []
  for (const command of commands) result.push(await execute(command))
  console.log(JSON.stringify(result))
})()
"""


def run(npm, env, binary, root, commands):
    program = [binary, "cache"] if binary else ["node", "--no-global-search-paths", "-e", ORACLE]
    inputs = [json.dumps(dict(root=str(root), **c)) for c in commands]
    return json.loads(subprocess.check_output(program, input=json.dumps(inputs).encode(),
                                             cwd=npm, env=env, timeout=90))


def put(key, data, **options):
    return dict(op="put", key=key, data=base64.b64encode(data).decode(), **options)


def address(root, section, digest):
    return root / section / digest[:2] / digest[2:4] / digest[4:]


def check_cache(npm, env, binary):
    keys = ["a", "b", "empty", "user/key", "@scope/name", "中文", 'quoted"\\value',
            "x\n\ty", "../parent", "make-fetch-happen:request-cache:https://test.invalid/p"]
    data = [b"a", b"b", b"", b"abc", b"a", "包".encode(), b"q", b"line\n", b"\x00\xff", bytes(range(256))]
    commands = [put(key, value, time=1000+index,
                    metadata=dict(index=index, headers={"x-test": "ok"}, text="汉字"))
                for index, (key, value) in enumerate(zip(keys, data, strict=True))]
    reads = [dict(op="get", key=k) for k in keys + ["not here"]] + [dict(op="ls")]
    with tempfile.TemporaryDirectory(prefix="cache-compat-", dir=npm.parent) as tmp:
        left, right = [Path(tmp) / d for d in ["npm", "lean"]]
        count = 0

        def step(ops):
            nonlocal count
            expected = run(npm, env, None, left, ops)
            actual = run(npm, env, binary, right, ops)
            if actual != expected:
                for op, a, b in zip(ops, expected, actual, strict=True):
                    if a != b:
                        raise AssertionError((op, a, b))
                raise AssertionError("cache API result count differs")
            a, b = snapshot(left), snapshot(right)
            if a != b:
                raise AssertionError([(k, a.get(k), b.get(k)) for k in a.keys() | b.keys()
                                      if a.get(k) != b.get(k)][:2])
            if (run(npm, env, binary, left, reads) != run(npm, env, None, right, reads)
                    or snapshot(left) != a or snapshot(right) != b):
                raise AssertionError("cross-reader mismatch or unexpected write")
            count += len(ops) + len(reads)

        step(reads)
        step(commands + reads)
        step([put("a", b"changed", time=990), put("a", b"latest", time=988),
              dict(op="forget", key="b", time=1300), dict(op="forget", key="not here", time=1301),
              put("empty", b"", time=1302, metadata=None)] + reads)
        for root in [left, right]:
            bucket = address(root, "index-v5", hashlib.sha256(b"a").hexdigest())
            bucket.write_bytes(bucket.read_bytes() + b'\ninvalid\t{"key":"a","integrity":null}\ntruncated')
            content = address(root, "content-v2/sha512", hashlib.sha512(b"latest").hexdigest())
            content.write_bytes(b"tampered")
            address(root, "content-v2/sha512", hashlib.sha512(b"abc").hexdigest()).unlink()
        step(reads)
        step([put("b", b"again", time=1400), put("a", b"new", time=1401)] + reads)
        target = Path(tmp) / "outside"
        target.mkdir()
        symlink = Path(tmp) / "symlink"
        symlink.mkdir()
        (symlink / "content-v2").symlink_to(target)
        attempt = json.dumps([json.dumps(dict(root=str(symlink), **put("blocked", b"data")))])
        child = subprocess.run([binary, "cache"], input=attempt.encode(), capture_output=True,
                               cwd=npm, env=env, timeout=10)
        if child.returncode == 0 or b"refusing cache symlink" not in child.stderr or snapshot(target):
            raise AssertionError("cache path escaped through a symlink")
    print(f"Cache interoperability: {count} operations match, symlink rejection passed.")
