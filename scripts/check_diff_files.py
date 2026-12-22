"""Check libnpmdiff's tar entry filters and Buffer.toString semantics."""

import itertools
import json
import random

from check_archive import encoded, tar_bytes
from check_data import check_values


def check_utf8(npm, env, binary):
    rng = random.Random(8675309)
    samples = [b"", "Hello，世界😀".encode(), bytes(range(256))]
    for lead in range(256):
        samples.append(bytes([lead]))
        for tail in [b"\x80", b"\xbf\x80", b"\x80\x80\x80", b"\xbf\xbf\xbf", b"\x90\x80x", b"\xa0\x80"]:
            samples.append(bytes([lead]) + tail)
    samples.extend(rng.randbytes(n % 50) for n in range(1000))
    check_values(npm, env, binary, "utf8Lossy", list(map(encoded, samples)), """
      console.log(JSON.stringify(inputs.map(s => Buffer.from(s,'base64').toString('utf8'))))
    """)


def diff_file_inputs():
    filters = [
        [], ["foo"], ["lib"], ["lib/"], ["./lib/"], ["./lib/index.js"], [".hidden"],
        ["*.js"], ["*a.js"], ["*ndex.js"], ["*"], ["./*"], ["**"], ["**/*.js"], ["lib/*.js"],
        ["lib/**"], ["lib/**/*.js"], ["lib/*/*.js"], ["*.{js,css}"], ["{lib,src}/index.js"],
        ["lib/?.js"], ["lib/[ab].js"], ["src/"], ["src", "lib"], ["index.js"], ["**/index.js"],
        ["lib\\index.js"], [".\\lib\\\\index.js"], ["lib\\*"], ["not-there"], ["./"],
        ["README.md", "*.sh"], ["*/*"], ["lib/**/*.TXT"], ["{lib,src}/**"], ["lib/.*"],
        ["package/lib"], ["*.jpg"], ["**/*.jpg"], ["*.json"], ["p*"], ["x"], ["*.js", "x"],
        ["/src"], ["/lib/"], ["*.{js,{jpg,css}}"], ["*.*"], ["lib/@(index|a).js"],
        ["lib/[a-z].js"], ["**/.*"], ["?oo"], ["lib/[!a].js"], ["lib/*/index.*"],
    ]
    names = ["lib/", "lib/index.js", "lib/a.js", "lib/b.js", "lib/list.txt", "lib/w/foo.css",
             "lib/sub/index.js", "lib/more/other/index.js", "lib/.hidden.js", "lib/.dot/a.js", "library",
             "src/index.js", "src/sub/nested.js", "foo/index.js", "foo", "foo.sh", "foot", "index.js",
             "README.md", "package.json", "中文.jpg", "x.jpg", "dir/数据.js", ".hidden", ".dot/sub.js"]
    inputs = []
    for root, plain in itertools.product(["package", "pkg"], [True, False]):
        a = tar_bytes({f"{root}/{name}": None if name.endswith("/") else ("old " + name)
                       for name in names}, not plain, links={f"{root}/link": "foo"})
        b = tar_bytes({f"{root}/{name}": b"new \xe0\x80\xbf" for name in ["index.js", "extra.js", "x",
                       "extra.sh", "lib/w/foo.css", "lib/sub/index.js", "lib/a.js", "lib/new.js"]}, not plain)
        inputs.extend(json.dumps([f, encoded(a), encoded(b)]) for f in filters)
    return inputs


def check_diff_files(npm, env, binary):
    inputs = diff_file_inputs()
    check_values(npm, env, binary, "diffFiles", inputs, """
      const read = require('./workspaces/libnpmdiff/lib/untar')
      Promise.all(inputs.map(async s => {
        const [diffFiles, a, b] = JSON.parse(s)
        const {files,refs} = await read([
          {prefix:'a/',item:Buffer.from(a,'base64')},
          {prefix:'b/',item:Buffer.from(b,'base64')}
        ], {diffFiles})
        return [...files].map(key => [key, ...['a/', 'b/'].map(side => {
          const r = refs.get(side+key)
          return r ? [r.content,r.mode] : null
        })])
      })).then(out => console.log(JSON.stringify(out)))
    """)
