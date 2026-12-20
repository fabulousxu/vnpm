"""Exercise libnpmdiff/test/format-diff.js and the underlying Myers path choices."""

import itertools
import json
import random

from check_data import check_values


def patch_cases():
    def file(name, before, after, old="100644", new="100644"):
        def side(text, mode):
            return {"content": text, "mode": mode} if text is not None else None
        return {"name": name, "a": side(before, old), "b": side(after, new)}

    many = [
        file("lib/same.js", "code", "code"),
        file("read me.txt", "one\n2\nthree\nfour\nfive\nsix\nseven\neight\n", "  one  \n2\nIII\nfour\nfive\nsix\nseven\n8"),
        file("bin/foo", "#!/bin/sh\n", "#!/bin/sh\n", new="100755"),
        file(".png", None, "image"),
        file("asset.jpg", "image", None),
        file(".dir/.name.jpg", "image", "IMAGE"),
        file("logo.PNG", "abc", "def"),
        file("empty", "", None),
        file("removed", "a\nb\n", None),
        file("new", None, "first\t\nlast\t"),
    ]
    for color, ignore, n, extra in itertools.product(
        (False, True), (False, True), (-5, -1, 0, 1, 2, 3, 15),
        ({}, {"diffNameOnly": True}, {"diffNoPrefix": True}, {"diffText": True},
         {"diffSrcPrefix": "l/", "diffDstPrefix": "r/", "tagVersionPrefix": "version-"})
    ):
        options = {"color": color, "diffIgnoreAllSpace": ignore, "diffUnified": n, **extra}
        yield {"files": many, "opts": options}

    values = ["", "\n", " \n", "\t", "a", "a\n", "a\r\n", "\na\n", "a\nb\na\n", "b\na\nb", "你好\n☀\n"]
    for a, b, ignore, n in itertools.product(values, values, (False, True), (0, 1, 3)):
        yield {"files": [file("text", a, b)], "opts": {"diffUnified": n, "diffIgnoreAllSpace": ignore}}

    rng = random.Random(812)
    alphabet = ["a\n", "b\n", "\n", "😀\n", " a \n", "b\t\n", "a\r\n", "b \n", "\ufeffb\xa0\n"]
    for i in range(1200):
        def text():
            raw = "".join(rng.choices(alphabet, k=rng.randrange(30)))
            return raw[:-1] if rng.randrange(4) == 1 else raw
        options = {"color": i % 5 == 0, "diffIgnoreAllSpace": i % 2 == 0, "diffUnified": rng.randrange(6)}
        yield {"files": [file("file", text(), text())], "opts": options}


def check_patches(npm, env, binary):
    inputs = [json.dumps(case) for case in patch_cases()]
    check_values(npm, env, binary, "diffPatch", inputs, """
      const format = require('./workspaces/libnpmdiff/lib/format-diff.js')
      const versions = {a:'1.0.0', b:'2.0.0'}
      Promise.all(inputs.map(raw => {
        const {files: data, opts} = JSON.parse(raw)
        const files = new Set(), refs = new Map()
        for (const {name, a, b} of data) {
          files.add(name)
          if (a) refs.set('a/' + name, a)
          if (b) refs.set('b/' + name, b)
        }
        return format({files, opts, refs, versions})
      })).then(results => console.log(JSON.stringify(results)))
    """)
