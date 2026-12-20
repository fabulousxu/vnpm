"""Package names and dependency selectors against the exact npm dependencies."""

from itertools import product
from check_data import check_values


def check_registry(npm, env, binary):
    names = ["", "-", ".", "..", "_", "fs", "FS", "Node_Modules", "favicon.ico", "punycode",
             "node:sqlite", "fs/promises", "x/y", "@scope/pkg", "@scope/.pkg", "@_scope/-pkg",
             "@team/_lib", "@x/a/b", "@@/x", "@team", "@/x", "@scope/", "foo@bar", "🌊", "中文",
             "A" * 214, "Z" * 215, "a" * 213 + "🙂", "@scope/" + "x" * 210, ". hidden"]
    for i in range(128):
        c = chr(i)
        names.extend([c, "x" + c + "y", c + "name", "@org/" + c + "pkg", "@a" + c + "/lib"])
    check_values(npm, env, binary, "packageName", names, """
      const validate = require('validate-npm-package-name')
      console.log(JSON.stringify(inputs.map(s => {
        const v = validate(s)
        return [v.validForOldPackages, v.validForNewPackages, v.errors || [], v.warnings || []]
      })))
    """)
    args = ["", "1.2.3", "foo", "foo@", "foo@@", "@test", "@test/x", "@test/x@", "@test/pkg@next",
            "bad name@1", " latest ", "*", "next", "@", "foo@@test", "foo@  ", "=1.2", "^1.0",
            "npm", "constructor", "toString", "_new", "node_modules", "favicon.ico", "1.2.3+alpha"]
    versions = ["", " ", "*", "latest", "next", "v1.2.3", "01.002.003beta", "1.2.3+build",
                "1.2.3-pre", "1.2.3.4", "1.x", "v1", ">=1 <2", "^1.0 || ^2", "1 - 2.3", "~1.2",
                "^0.0.1", "~>1", ">= 0.0.0", "v2.0.0-rc.1", " 1.2.3 ", "x beta", "1.2.3-alpha+one",
                "tag!", "a b", "%20", "one&two", "#beta", "+abc", "@team", "@x@y", "UTF-8", "中文",
                "bad+tag", "beta+meta", "@", "no!name", "npm", "node_modules", "000", "1.x.2", " -a"]
    for name, version in product(["foo", "@org/bar", "URL", "node_modules", "bad name", "_name",
                                  "x*test", "@test", "@scope/.m", "@scope/_x", "@scope/a.b"], versions):
        args += [name + "@" + version, name + "\0" + version]
    check_values(npm, env, binary, "registrySpec", args, r"""
      const npa = require('npm-package-arg')
      const error = e => ['error', e.code || '', e.message]
      function purl (res, registry) {
        try { return ['ok', npa.toPurl(res,registry)] }
        catch (e) { return error(e) }
      }
      console.log(JSON.stringify(inputs.map(value => {
        try {
          const [name, spec] = value.split('\0')
          const r = spec === undefined ? npa(name) : npa.resolve(name, spec)
          return [r.type, [r.raw,r.name,r.scope,r.escapedName,r.rawSpec], r.fetchSpec, String(r),
            purl(r), purl(r,'https://packages.example.test')]
        } catch (e) { return error(e) }
      })))
    """)
