"""Package names and dependency selectors against the exact npm dependencies."""

from itertools import product
from check_data import check_values
from check_lowercase import check_lowercase


def check_registry(npm, env, binary):
    check_lowercase(npm, env, binary)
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


def check_specs(npm, env, binary):
    files = [".", "..", "./", ".hidden", "./name", "./lib-1.2.3.tgz", "./../", "../src",
             "../../src", "../../../../dir", "/root", "/", "/a/b", "./a/./b/../lib", "file:",
             "file:./", "file:../foo", "file:./foo", "file:///../foo", "file://foo/bar",
             "file:/../s", "file:././x", "file://../test", "file:///a/b/", "file:~/dir",
             "file:~", "~/", "~/file.tgz", "../~/src", "file:foo#bar", "file:a ?x%20",
             "file:src/lib//dir/../", "file:../../x.tgz", "file:./a b", "file:///中/文",
             "./[pkg]~a^b|c#", "dir/lib/pkg", "foo.tgz", "foo.tar.gz", "foo.tar", "a.TGZ",
             r"file:foo\bar", r"C:\temp\file.tgz", "C:/test", "FILE:foo", "./@org/b@1"]
    args = ["", "@org/name", "1.0.0", "name@^1.2.3", "npm:", "npm:bar", "NPM:bar@1",
            "npm:@scope/thing@^2.0.0", "npm:bad name", "npm:other@npm:name@1",
            "npm:npm:npm:foo", "npm:./local", "npm:*", "npm:github:org/repo",
            "npm:git+https://host.test/a.git", "npm:https://a.test/x.tgz", "npm:@bad",
            "npm:node_modules@1", "npm:^2.3", "npm:1.2.3", "npm:pkg@next", "npm:foo@1.2+3",
            "https://example.test/pack.tgz", "http://a.test/pkg?tag=1#part", "https://",
            "https://bad host/x", "https://example.test:8080/foo bar", "http://[::1]/a.tgz",
            "workspace:*", "link:../pkg", "portal:/a", "ftp://a.test/", "ssh://a.test/repo.git",
            "git@host.test:owner/proj.git", "git@github.com:owner/proj.git#main",
            "git+ssh://git@host.test:owner/proj.git", "git+ssh://host.test:22/owner/a#main",
            "git+file:///a/b/c.git#v1", "git+file://C:/one/two.git", "git+ftp://host.test/a",
            "git+rsync://host.test/a", "git+https://host.test:999999/a", "git:foo", "git://x",
            "a/b", "dir/foo.tgz", "a/b/c", "foo/bar#dev", "gist:abc123", "gitlab:team/sub/repo",
            "https://github.com/u/p/tree/master", "https://github.com/u/p/archive/main.tar.gz",
            "https://gitlab.com/gr/sub/p/-/archive/v1/p.tar.gz", "https://bitbucket.org/u/p/get/a",
            "https://git.sr.ht/~owner/project", "https://gist.github.com/me/abcdef/raw/3/x.js",
            "https://www.github.com/org/pkg.git", "git+https://user@github.com/x/y.git",
            "git+ssh://git@github.com:o/p.git", "user@not-a-host:foo", "git@x.y:org/a"]
    for scheme, host in product(["git", "git+ssh", "git+https", "https", "http", "ssh"],
                                ["github.com", "gitlab.com", "bitbucket.org", "gist.github.com",
                                 "git.sr.ht", "git.example.test"]):
        args.append(f"{scheme}://{host}/org/repo.git#v2.1")
    for url, fragment in product(
            ["org/repo", "github:org/pkg", "gitlab:group/project", "gist:me/abcdef",
             "bitbucket:org/project", "sourcehut:~user/project", "git+ssh://git@host.test:u/r.git",
             "git+https://host.test/x.git", "git://github.com/org/name.git"],
            ["", "#", "#main", "#release/next", "#semver:^1.2.3", "#semver:%5E2::path:dist",
             "#path:packages/foo", "#path:foo::main", "#main::path:a::path:b", "#a::b",
             "#a::semver:2", "#semver:2::main", "#semver:1::semver:2", "#extra:abc::test:x",
             "#path:a%20b::semver:%3E%3D1", "#semver:%2", "#a::", "#::main", "#path:/pkg"]):
        args.append(url + fragment)
    files.extend(["./..", "../..", "file:~/../file", "file:~//x", "file:~/./dir/..", "file:foo/",
                  "file:////server/u", "file:////a/../b", "file:///./path", "file://///~/x",
                  "file:foo%20bar.tgz", "file:///tmp/a%2Fb", "file://localhost/x", "file:/C:/a/../x",
                  "file:./a%25", "file:a?b#c", "file:../foo@bar.tgz", "file:foo/./~", "a/b/"])
    args.extend(["foo/", "a//b", "https://github.com/a/b/", "http://host.test:65536",
                 "http://a:test/b", "https://x/y.tgz?&", "github:org/pkg.git#feature%2Fx",
                 "github:", "github:/org/project", "github:org/name?x#branch", "github:pkg",
                 "github:pkg.git", "gitlab:group/repo.git#main", "gist:id#abc", "gist:/id",
                 "git://example.org/a/b/../c.git", "git+ssh://git@x:12345", "git+https://EXAMPLE.ORG",
                 "git+https://host.test/%20#semver:%GG", "git+ssh://git@x:123abc/project",
                 "git+ssh://git@x:33/a", "git+https://example.org/中文.git#feature branch",
                 "user/proj#semver:%E4%B8%AD", "foo/bar?baz", "npm:foo@file:pkg", "npm:foo@*"])
    for path in ["/..", "/../..", "/%2E/one/.%2E/x", "/foo/..", "/a/.", "/a//b/", "/a//../b",
                 "/a?bar/../data", "/name with spaces?label=one two", "/a/b/../x#semver:%3E1"]:
        args.append("git+https://example.test" + path)
    cases = []
    for prefix in ["", "tool@", "@scope/pkg@", "alias\0"]:
        for where in ["/a/b", "/work dir/nested/a", "/"]:
            cases.extend(where + "\0" + env["HOME"] + "\0" + prefix + arg for arg in files)
        cases.extend("/a/b\0" + env["HOME"] + "\0" + prefix + arg for arg in args)
    check_values(npm, env, binary, "spec", cases, r"""
      const npa = require('npm-package-arg')
      let warnings
      process.on('log', (level, topic, text) => {
        if (level === 'warn' && topic === 'npm-package-arg') warnings.push(text)
      })
      console.log(JSON.stringify(inputs.map(value => {
        warnings = []
        const [where, home, name, spec] = value.split('\0')
        if (home !== require('node:os').homedir()) throw new Error('HOME mismatch')
        try {
          const r = spec === undefined ? npa(name, where) : npa.resolve(name, spec, where)
          return [String(r), r, warnings]
        } catch (e) { return ['error', e.code || '', e.message] }
      })))
    """)
