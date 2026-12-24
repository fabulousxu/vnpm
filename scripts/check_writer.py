"""Compare entire portable tgz files with pacote's directory fetcher."""

import json
from pathlib import Path
import random
import shutil
import tempfile

from check_cli import snapshot
from check_data import check_values
from check_pack_patterns import locale_paths


def scenarios():
    simple = {"name": "p", "version": "1.0.0"}
    yield {}, {}, None
    yield simple, {}, "  "
    for name in ["p.js", "bin/p.js", "index.js", "./index.js", {"p": "index.js", "q": "lib/p.js"}]:
        for mode in [0o600, 0o644, 0o664, 0o711, 0o777]:
            yield simple | {"bin": name}, {
                key: (b"#!/usr/bin/env node\n", mode) for key in ["p.js", "bin/p.js", "index.js", "lib/p.js"]
            }, None
    for length in [1, 91, 92, 93, 99, 100, 101, 157, 245]:
        yield simple, {"a" * length: b"plain", ("b/" * length) + "test": b"deep"}, "  "
    for name in ["hello world", "A/🐱.js", "你好.txt", "文" * 57 + ".json", "@name/a", "d/é",
                 "x" * 116 + ".txt", "家/" * 26 + "foo", "δ/程序/🦊", "file\nname"]:
        yield simple, {name: (b"abc", 0o755)}, "\t"
    rng = random.Random(380)
    for size in [0, 1, 9, 95, 510, 511, 512, 513, 1023, 1024, 1025, 65537, 202509]:
        yield simple, {"binary": rng.randbytes(size)}, None
    for indent in [None, "", "\t", "   ", "\r\n"]:
        yield simple | {"patchedDependencies": {"p@1": "./fix.patch"}, "files": ["*.patch", "lib"]}, {
            "fix.patch": b"exclude", "other.patch": b"include", "lib/file": b"module"
        }, indent
    yield simple, {f"dir/{i}.txt": str(i).encode() for i in range(257)}, "  "
    yield simple, {"lib/a.js": b"console", ".npmignore": b"*.tmp", "tmp/a.tmp": b"should not ship",
                   ".npmrc": b"dummy", "package-lock.json": b"{}", ".git/config": b"nothing"}, None
    for names in locale_paths():
        yield simple, {name: f"file {i}\n".encode() for i, name in enumerate(names)}, "  "


def check_writer(npm, env, binary):
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp)
        node = shutil.which("node", path=env["PATH"])
        if not node:
            raise SystemExit("Node is required for the gzip backend")
        ordinary, deep = [], []
        for n, (pkg, extra, indent) in enumerate(scenarios()):
            folder = root / str(n)
            folder.mkdir()
            raw = json.dumps(pkg, indent=indent if indent != "\r\n" else "  ")
            if indent == "\r\n":
                raw = (raw + "\n").replace("\n", "\r\n")
            (folder / "package.json").write_text(raw)
            for name, content in extra.items():
                body, mode = content if isinstance(content, tuple) else (content, 0o644)
                dest = folder / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(body)
                dest.chmod(mode)
            (folder / "linked").symlink_to("package.json")
            group = deep if any(path.count("/") > 200 for path in extra) else ordinary
            group.append(json.dumps({"dir": str(folder), "node": node}))
        before = snapshot(root)
        oracle = """
          const pacote = require('pacote')
          const Arborist = require('@npmcli/arborist')
          const run = async () => {
            const results = []
            for (const input of inputs) {
              const {dir} = JSON.parse(input)
              const tar = await pacote.tarball('file:'+dir, {
                Arborist, offline:true, cache:process.env.npm_config_cache, _isRoot:true, ignoreScripts:true
              })
              results.push(tar.toString('base64'))
            }
            console.log(JSON.stringify(results))
          }
          run()
        """
        for inputs in [deep, ordinary]:
            check_values(npm, env, binary, "tarWriter", inputs, oracle)
        if snapshot(root) != before:
            raise AssertionError("packing changed the source directories")
