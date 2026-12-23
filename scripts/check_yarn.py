"""Yarn v1 parser, emission and pinning from the Arborist yarn-lock and shrinkwrap tests."""

from itertools import product
import json

from check_data import check_values


def entry(name="a", requested="^1", version="1.0.0", package="a", host="registry.yarnpkg.com", integrity=None):
    value = f'{name}@{requested}:\n  version "{version}"\n'
    if host:
        value += f'  resolved "https://{host}/{package}/-/{package.split("/")[-1]}-{version}.tgz#legacy"\n'
    if integrity:
        value += f'  integrity {integrity}\n'
    return value


def cases(npm):
    for fixture in ["tap-with-yarn-lock", "yarn-stuff"]:
        path = npm / "workspaces/arborist/test/fixtures" / fixture / "yarn.lock"
        yield dict(text=path.read_text())
    for raw in ["", "# hello", "not a lock", "\nasdf@foo:\n  this !is not vlid\n",
                "\nasdf@foo:\n  dependencies:\n    foo bar baz blork\n",
                "bar@foo:\n  version \"1.2.3\"\n  dependencies:\n\nfoo@bar:\n  version \"1.2.3\"",
                'a@^1, "a@~1", a@1:\r\n  version "1.0.0"\r\n  dependencies:\r\n    x "^1.0"\r\n',
                'x@abc:\n  meta "hello world"\n  dependencies:\n    @hello/pkg "*"\n',
                'a@1:\n  resolved url#remove\n  version 1.0.0\n\nbad\n',
                '"@scope/a@npm:a@^1":\n  version "1.0.0"\n  foo:\n    "true-name" "git+file:/a"\n']:
        yield dict(text=raw, specs=["a@1", "foo@bar"])
    for name, req, pkg, host, locked in product(
            ["a", "@scope/a"], ["1", "^1", "latest", "npm:a@^1"], ["a", "other", "@scope/a"],
            ["registry.yarnpkg.com", "registry.npmjs.org", "registry.invalid", None], [True, False]):
        text = entry(name, req, package=pkg, host=host, integrity="sha512-YWJj")
        yield dict(text=text, specs=[name+"@"+req, name, "other@^1"], locked=locked)


    # yarn-lock.js "invalid yarn lockfile data throws". Match both the
    # partial table and diagnostic, including UTF-16 rather than byte offsets.
    for newline, lead, item, end in product(
            ["\n", "\r\n"], ["", "# 😀", "junk\r#suffix", "# a\r#b", "#\r\r"],
            [":", "bad", "\ufeffnot-a-header:", "  :", "  x:", "  x a", "  x ",
             "  x  ", "  x \"\"", "  x a ", "  x \"a ", "  x \"a b\"",
             "  x a\tb", "  x\ty z", "  x\u2028a z", "  x a\u2029b", "     a b",
             "   a b", "    k \"1 2\"", "    k v", "    k v ", "\r  x y", "lost\r  x y",
             "lost\r  bad", "\r", "\r\r", "  resolved url#first#second", "  x '''"],
            ["", "\n", "\r", "\r\n"]):
        yield dict(text=newline.join([lead, "a@1:", "  version 1", "  dependencies:", item]) + end)
    for header, meta in product(
            ['"a@1, two",a@x', 'a@1, a@2', 'a@1,  a@1', 'a@1, "a@two, three"',
             'a@1, ""', 'a@1, "x', 'a@^1,    a@~1', 'a@1, a@2, '],
            ['version "1.0.0"', 'resolved "url#legacy"', 'extra "abc xyz"', 'version 2']):
        yield dict(text=f'{header}:\n  {meta}\n')

def check_yarn(npm, env, binary):
    check_values(npm, env, binary, "yarn", list(map(json.dumps, cases(npm))), """
const Yarn = require('./workspaces/arborist/lib/yarn-lock.js')
const Shrinkwrap = require('./workspaces/arborist/lib/shrinkwrap.js')
console.log(JSON.stringify(inputs.map(s => {
  const d = JSON.parse(s), tree = new Yarn(), lock = new Shrinkwrap({path:'/fixture'})
  let error = null
  try { tree.parse(d.text) }
  catch(e) { if (!e.line) throw e; error = [e.position,e.line,e.content] }
  const body = tree.toString()
  const entries = Object.fromEntries([...tree.entries].map(([key, val]) =>
    [key,Object.fromEntries(Object.entries(val).filter(([,v])=>v!==null))]))
  lock.yarnLock = tree
  lock.loadedFromDisk = !!d.locked
  const lookups = (d.specs || []).map(spec => {
    const opts = {}
    const target = lock.checkYarnLock(spec,opts)
    return [target.raw,opts.resolved,opts.integrity]
  })
  return [error,body,entries,lookups]
})))
""")


def tree_yarn():
    from check_solve import example
    for dep, host, integrity, npm_lock in product(["a", "alt"], ["registry.npmjs.org", "registry.yarnpkg.com"],
            [None, "sha1-zc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc0=", "sha512-YWJj", "sha1-YWJj"], [False, True]):
        kw = {}
        if npm_lock:
            kw["lock"] = {"lockfileVersion": 3, "packages": {"": {}}}
        req = "^1" if dep == "a" else "npm:a@1"
        yield example({dep: req}, yarn=entry(dep, req, host=host, integrity=integrity), **kw)
    for extra in [entry("a", "1", host=None), "garbage", entry("a", "1") + "\ngarbage\n",
                  entry("a", "1") + "\n" + entry("b", "1", package="b")]:
        yield example({"a": "1"}, yarn=extra)


def pinned_archives(invalid=False):
    import hashlib
    import base64
    from check_archive import package_bytes
    from check_solve import example
    for name, resolved in [("remote", "{URL}remote.tgz"), ("p", "file:p.tgz")]:
        pkg = {"name": name, "version": "1.0.0"}
        for mode in (["invalid"] if invalid else ["none", "sha1", "sha512", "bad"]):
            text = f'{name}@1:\n  version "1.0.0"\n  resolved "{resolved}"\n'
            if mode != "none":
                if mode in ["invalid", "bad"]:
                    sri = "nope" if mode == "invalid" else "sha512-YWJj"
                else:
                    digest = hashlib.new(mode, package_bytes(pkg)).digest()
                    sri = mode + "-" + base64.b64encode(digest).decode()
                text += "  integrity " + sri + "\n"
            yield example({name: "1"}, ["--allow-remote=all", "--allow-file=all"],
                          dict(allowRemote="all", allowFile="all"), yarn=text, tarball=pkg)


def check_unknown_digest(npm, binary, isolated_env):
    from check_solve import pair
    for i, d in enumerate(pinned_archives(True)):
        a, b = pair(npm, binary, isolated_env, f"yarn-invalid-{i}", d)
        name = d["tarball"]["name"]
        if a[0][:2] != [None, []] or a[0][2]["node_modules/"+name][2] != "1.0.0" or a[3]:
            raise AssertionError((d, a))
        if [r[1] for r in a[1]] != (["/remote.tgz"] if i == 0 else []):
            raise AssertionError((d, a[1]))
        if b[0] != [["EINTEGRITY", "No valid integrity hashes to check against", None, None], [], None]:
            raise AssertionError((d, b))
        if b[1] or b[3] or any("/_cacache/" in k for k in b[2]):
            raise AssertionError((d, b))
        if {k: v for k, v in a[2].items() if not k.startswith("cache/")} != b[2]:
            raise AssertionError((d, a[2], b[2]))
    print("Yarn malformed integrity: 2 upstream acceptances and vnpm refusals checked separately.")
