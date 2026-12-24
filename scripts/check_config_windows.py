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


def windows_parent_cases():
    starts = ["", ".", "..", "X:", "x:rel", "q:/", "é:", "0:", r"C:\Users", "/", "\\", "//", "///",
              "//server/", "//server/share", "//server//share/", "//Server/共享/Δ", r"\\δοκιμή\π",
              "//?", "//./", "//?/C:", "//?/UNC/example/share", "\\\\?\\UNC\\x", "\\\\..\\foo\\",
              r"\\.\volume", "😀", "Ｄ:", "//C:", "/C:", "node", "  "]
    names = ["", ".", "..", "node.exe", "path/to/node", r".\node.exe", "a/../b/.", "x:abc",
             "1:2", r"根\项目\包", "🚲", "a\x00b", "é\u0301", "CON", " "]
    separators = ["", "/", "\\", "//", "\\/", "/\\", "\\\\", "///"]
    for i, (base, sep, tail) in enumerate(product(starts, separators, names)):
        yield base + sep + tail
        yield base + sep + tail + separators[i % (len(separators) - 1) + 1]
    rand = Random(20261224)
    for _ in range(3600):
        yield rand.choice(starts) + "".join(rand.choice(separators) + rand.choice(names)
                                            for _ in range(rand.randrange(1, 7)))


def check_windows_parents(npm, env, binary):
    # Config calls dirname before resolve for the executable's parent, and
    # repeatedly when looking for the project. Keep the raw input spelling.
    inputs = list(windows_parent_cases())
    if len(inputs) != 11040:
        raise AssertionError(("win32 dirname coverage", len(inputs)))
    check_values(npm, env, binary, "winParents", inputs, r"""
      const p = require('node:path').win32
      console.log(JSON.stringify(inputs.map(path => {
        const out = [p.dirname(path)]
        for (let current = path; ; current = p.dirname(current)) {
          out.push(current)
          if (p.dirname(current) === current) return out
          if (out.length > path.length + 3) throw new Error('unbounded dirname chain')
        }
      })))
    """, deny_tcp=True)


def drive_cases():
    cwds = ["C:\\", "C:\\base\\dir", "c:\\Team", "D:\\work", "X:\\π\\a",
            r"\\server\share", r"\\server\share\π", r"\\?\D:\path", r"\\.\Volume\x"]
    settings = [{}, {"=C:":r"C:\there\home"}, {"=C:":r"c:\data","=D:":r"D:\配置\目录"},
                {"=d:":r"d:\perdrive"}, {"=D:":"D:\\","=X:":r"X:\more"}, {"=C:":"","=D:":""}]
    pieces = ["", ".", "..", "a/../b", "node_modules", "🪟", "/p", "\\", "D:", "D:..",
              "c:", "c:foo", "C:../lib", "x:rel", "Y:bin", "Z:/dir", "//server/share", "//?/D:/x"]
    for cwd, env in product(cwds, settings):
        yield json.dumps([cwd, env, []])
        for item in pieces:
            yield json.dumps([cwd, env, [item]])
        for prior, item in product(["C:", "D:\\app", "d:rel", "x:/drive", "C:/a", "/root", "//s/r/foo"], pieces):
            yield json.dumps([cwd, env, [prior, item]])


def check_windows_drives(npm, env, binary):
    # Only inject cwd and per-drive directory strings. No native drive mounts.
    inputs = list(drive_cases())
    if len(inputs) != 7830:
        raise AssertionError(("win32 drive coverage", len(inputs)))
    check_values(npm, env, binary, "winDrives", inputs, r"""
      const p = require('node:path').win32
      // Model local drive state inside this process. No chdir or filesystem access.
      const cwd = process.cwd
      const env = process.env
      let results
      try {
        results = inputs.map(raw => {
          const [directory, drives, args] = JSON.parse(raw)
          process.cwd = () => directory
          const state = {...env}
          for (const [name, path] of Object.entries(drives)) {
            state[name.toUpperCase()] = state[name.toLowerCase()] = path
          }
          process.env = state
          return p.resolve(...args)
        })
      } finally {
        process.cwd = cwd
        process.env = env
      }
      console.log(JSON.stringify(results))
    """, deny_tcp=True)
