"""Workspace file: rebasing and containment against POSIX node:path."""

import json
import random

from check_data import check_values


ORACLE = """
const { resolve, relative } = require('node:path').posix
console.log(JSON.stringify(inputs.map(row => {
  const [root, base, path] = JSON.parse(row)
  const dest = resolve(root, path)
  const rel = relative(base, dest)
  const project = relative(root, dest)
  return [dest, rel, resolve(base, rel), project === '..' || project.startsWith('../')]
})))
"""


def rows():
    roots = ("/", "/tmp/project", "/tmp/x/../project//", "/workspace/内部/../🗃")
    for root in roots:
        for base in (root, root + "/pkgs/b", "/tmp", "/tmp/another", root + "/a///b/.."):
            for target in ("", ".", "..", "../..", "../p", "/p", "/tmp/project2", "/tmp/project",
                           "./pkgs/b", "pkgs/../..name", "//a//b", "a\\b", "a/b/../../../../..",
                           " a/ e /%2e", "a:b", "\x00", "...", "/.././/", "/" + "/".join(["z"] * 128)):
                yield root, base, target
    rng = random.Random(0xF11E)
    def raw():
        pieces = ["", "", ".", "..", "..", "...", "🚚", "%2F", "\\", ":", "\n", "p", "p2",
                  "@scope", "a", "x ", "é", "e\u0301", ".git"]
        return "/".join(rng.choices(pieces, k=rng.randrange(1, 18)))
    for _ in range(4096):
        root = "/" + raw()
        yield root, rng.choice([root, ""]) + "/" + raw(), raw()


def check_paths(npm, env, binary):
    check_values(npm, env, binary, "workspacePaths", [json.dumps(row) for row in rows()],
                 ORACLE, deny_tcp=True)
