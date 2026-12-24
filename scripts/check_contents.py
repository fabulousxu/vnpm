"""test/lib/utils/tar.js — check every returned field and the two digest encodings."""

import json
import random
import tarfile

from check_archive import encoded, samples, tar_bytes
from check_data import check_values
from check_pack_patterns import locale_paths


def archives():
    yield from samples()
    paths = ["package/", "package/node_modules/", "package/node_modules/@group/a/package.json",
             "package/node_modules/@group/b/lib.js", "package/node_modules/lib/node_modules/extra",
             "package/node_modules/@group/a/index.js", "package/node_modules/lib/test.js",
             "package/package.json", "package/中文", "package/空文档", "root/dir/", "root/a.sh"]
    names = [f"package/{s}" for s in ("readme", "LICENSE.md", ".gitignore", "_name", "012",
             "-ABC", "s-1024", "s-0001", "s-001", "s-1", "s-11", "s-2", "file2A", "file002a",
             "file002A", "file2a", "File01", "1a", "10a", "1b", " ", "README", "~", "+", "!")]
    rng = random.Random(34611)
    for fmt in (tarfile.USTAR_FORMAT, tarfile.GNU_FORMAT, tarfile.PAX_FORMAT):
        for compressed in (False, True):
            for items in (paths, names, paths + names, []):
                for _ in range(4):
                    rng.shuffle(items)
                    files = {k: None if k.endswith("/") else bytes(rng.randrange(987)) for k in items}
                    yield tar_bytes(files, compressed, fmt, {"package/bin-link": "x",
                        "package/node_modules/linked": "existing", "root/link": "../unresolved"})
    for names in locale_paths():
        for items in [names, names[::-1]]:
            yield tar_bytes({"package/" + name: str(i) for i, name in enumerate(items)})


def check_contents(npm, env, binary):
    packages = [{"name": "p", "version": "1.0.0"}, {"name": "@s/p", "version": "1.2.3"},
                {"name": "a@b/c/d", "version": "2", "_id": "input-id"}]
    cases = [json.dumps({"pkg": pkg, "bytes": encoded(data)}) for data in archives() for pkg in packages]
    check_values(npm, env, binary, "contents", cases, """
      const { getContents } = require('./lib/utils/tar.js')
      Promise.all(inputs.map(async input => {
        const { pkg, bytes } = JSON.parse(input)
        return JSON.stringify(await getContents(pkg, Buffer.from(bytes, 'base64')))
      })).then(results => console.log(JSON.stringify(results)))
    """)
