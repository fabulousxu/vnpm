"""Lexical Windows path tests on any host, independent of filesystem access."""

from itertools import product
import json
from random import Random

from check_data import check_values


def check_windows_paths(npm, env, binary):
    # lib/npm.js globalDir and localDir, workspaces/config/lib/index.js
    # loadLocalPrefix. Exercise both name separators on all hosts.
    starts = [
        "C:/base/dir", r"c:\folder", "R:/", "D:/folder/name", "D:dir", "C:",
        "//example/share", r"\\exam ple\共享\根", "//?/C:/a", "/", "/usr/local", "",
    ]
    pieces = [
        "", ".", "..", "a", "é", "...", "a/../../b", "/foo", "\\", "\\root", "0:",
        "C:relative", "C:", "c:/dir", "x:/n", "D:foo", "é:x", "1:foo", "/C:/dir",
        "/x/y///", "\\//server/share", "//server", "///server/share", "//server///share/",
        "//server/share/..", r"\\x\y\z\..\..\d", "//?/C:/dir", r"..\level", r"C:\a/b\..\c",
        "a///./b", " . ", "abc ", "\t", "node_modules", "中/文", "🔖", "%20", "a:1", "c::",
    ]
    cases = [[root, segment] for root, segment in product(starts, pieces)]
    cases += [[base, left, right] for base, left, right in product(
        starts, ["C:relative", "R:/", "//volume/share/root", "D:dir", "\\a", "..", "C:"], pieces)]
    rand = Random(20261223)
    for _ in range(4200):
        args = [rand.choice(starts)]
        for _ in range(rand.randrange(1, 5)):
            args.append(rand.choice(("/", "\\", "", "//")).join(
                rand.choice(pieces) for _ in range(rand.randrange(1, 4))))
        cases.append(args)
    # Resolve and dirname differ at device namespace roots. Append
    # a separate corpus to keep the seeded sample stable.
    namespaces = ["//?/C:/a", "//./Volume/abc", "//?/UNC/server/share", "//./device/leaf",
                  "//?/UNC/resource", "//?/C:", "//?/a/../../dir", "//./", "//?/"]
    cases += [[base, left, right] for base, left, right in product(
        namespaces, ("", "..", "../../..", "/reset", "D:rel", "//?/C:/", "//./x"), pieces)]
    inputs = [json.dumps([str(npm), args], ensure_ascii=False) for args in cases]
    check_values(npm, env, binary, "winPaths", inputs, r"""
      const p = require('node:path').win32
      console.log(JSON.stringify(inputs.map(row => {
        const [cwd, args] = JSON.parse(row)
        if (process.cwd() !== cwd) throw new Error('unexpected fixture cwd')
        const dir = p.resolve(...args)
        const out = [dir, p.resolve(dir, 'node_modules'), p.resolve(dir, 'node_modules')]
        for (let d = dir; ; d = p.dirname(d)) {
          out.push(d)
          if (p.dirname(d) === d) return out
        }
      })))
    """, deny_tcp=True)


def check_windows_fields(npm, env, binary):
    # workspaces/config/lib/parse-field.js home substitution. Use the pinned
    # env expander and select Windows path operations explicitly on Linux.
    inputs = []
    for cwd, home, node, supplied, value in product(
        ("C:/work/dir", "D:/", "//host/share/repo"),
        (r"C:\Users\u", "D:/user", "//host/home/me", "../user", ""),
        ("C:/node/node.exe", "D:/node.exe", "//server/bin/node.exe"),
        ("", "C:/app", " ../custom ", "${DIR}/dir", "~/pkg", "~\\pkg", "//host/share/app"),
        (".", "..", r".\bin", " ~/pkg ", "~", "~//x", "~\\..\\bin", "~/../some",
         "/root", "C:/abs", "${DIR}\\lib", "${MISSING?}/etc", "null", "中/🚦", "C:/a/../../../b"),
    ):
        settings = {"PREFIX": supplied, "DESTDIR": "C:/ignored", "DIR": "D:/tools"}
        inputs.append(json.dumps([cwd, home, node, settings, value], ensure_ascii=False))
    check_values(npm, env, binary, "winFields", inputs, r"""
      const p = require('node:path').win32
      const expand = require('@npmcli/config/lib/env-replace.js')
      console.log(JSON.stringify(inputs.map(row => {
        const [cwd, home, node, env, val] = JSON.parse(row)
        const field = raw => {
          const s = expand(raw.trim(), env)
          return home && /^~[\\/]/.test(s) ? p.resolve(cwd, home, s.slice(2)) : p.resolve(cwd, s)
        }
        return [field(val), field(env.PREFIX || p.dirname(node))]
      })))
    """, deny_tcp=True)
