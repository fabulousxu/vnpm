"""Compare both observable key order and the saved npmrc bytes against pinned ini."""

from itertools import product
from random import Random
from pathlib import Path
import subprocess
import tempfile

from check_cli import Case, check_cases, fixture, snapshot
from check_data import check_values
from test_ports import guard


def command_inputs():
    # workspaces/config/test/index.js, parse-field.js and test/lib/commands/config.js.
    return [
        "tag=first\ntag=last\n",
        "tag = alpha#note\n",
        "tag='\"abc\"'\n",
        "tag='  a b  '\n",
        "tag='42'\n",
        "tag='1e3'\n",
        "tag='[\"a\",\"b\"]'\n",
        "tag='{\"name\":\"v\"}'\n",
        "tag[] = one\ntag = two\n",
        "tag=one\ntag[]=two\ntag=three\n",
        "tag=one\ncolor=false\ntag=two\n",
        "tag=true\ncolor=true\nca=true\n",
        "ca[]=one\nca[]=two\n",
        "ca=one\nca[]=two\nca=three\n",
        "ca=\"a\\n\\nb\"\n",
        "ca='[\"a\",\"b\"]'\n",
        "ca='[1,2,null,false]'\n",
        "tag= hello \n",
        " tag = abc \n",
        "﻿tag=abc\n",
        "tag=abc\rcolor=always\r",
        "[tools]\nx=1\n[tools]\ny=2\n",
        "[tools.foo]\na=1\n[tools.bar]\nb=2\n",
        "[tools.a]\nfoo=1\n[other]\nname=x\n[tools]\ny=2\n",
        "[empty]\n[tools]\na=1\n[unused]\n",
        "[foo.bar]\nx=1\n[foo]\ny=2\n[bar]\ny=3\n",
        "[foo\\.bar]\nx=1\n",
        "[foo.escaped\\.name]\ny=2\n",
        "[x]\na=1\n[y]\nb=2\n[x]\nz=3\n",
        "[]\ntag=foo\n",
        "[tag]\nx=1\n",
        "[color]\nx=1\n",
        "tag=foo\n[tag]\nvalue=a\n",
        "tag=foo\n[tag.a]\nvalue=b\n",
        "  [x]\ntag=2\n",
        "[foo]]\ntag=foo\n",
        "=abc\ntag=1\n",
        "=abc\n",
        "[]\n",
        "  =empty\ntag=value\n",
        "\"\"=str\n",
        "tag=one\\#two\\;three\n",
        "tag='null'\n",
        "tag=\"true\"\n",
        "[test]\nvalue=1\n[test.color]\nx=2\n[test.a]\nz=4\n",
        "ca='a\\nb'\ncolor=always\n",
        "ca[]='a=b'\nca[]='c'\n",
        "all=false\nall[]=true\n",
        "tag=\"json\\nnewline\"\n",
        "tag= x ; note\n",
        "ca='1'\n",
        "color='true'\n",
        "tag=abc\n[tools]\nx=1\n[empty]\n",
        "tag='0.123456789123456789'\n",
        "tag='[]'\n",
        "ca='[]'\n",
        "tag='{}'\n",
        "tag='é'\ntag=first\n",
        "tag='\"\"'\n",
        "tag='abc' # trailing\n",
        "tag=\nca\n",
        "tag='one' \n",
        "  # note\n \n\t; hi\ntag=value\r\n",
        "tag=\"test#a; b\"\n",
        "tag=abc\\\\#comment\n",
        "tag=first\nca[]=a\ncolor=true\nca[]=b\n",
    ]


def mixed_documents(seed=20261223, count=5000):
    rng = Random(seed)
    choose = rng.choice
    keys = "x y abc a b z a.b a.1 01 0 32 5 _ test . :key @o:registry hi/ 😀 名 [] key[]".split()
    values = [
        "", "one", "true", "false", '"true"', "foo=bar", '"#text"', "'-2.5'", '"\\x22"',
        """'[1,{"x":true}]'""", """'{"a":"ok"}'""", "ß", '"åç"', "''",
    ]
    sections = [
        "a", "a.b", "b", "a.b.c", "x", "x.y", r"x\.y", r"a\.b", r"a\.b.z", "32", "", "a.1",
        "a.0.z", "3", "[bracket]", "x.a.b", "a.1.0", "a.b.2", "a.b.z", "b.a.b", "z", "x..y",
        ".a", "b.", "d..", "x.y.z",
    ]

    def line():
        tag = rng.randrange(7)
        if tag in (0, 1):
            return "[" + choose(sections) + "]"
        if tag == 2:
            return choose(["#xxx", ";foo", "  ", "", " =  ", "[x] ;", "[y]]", "[x]  ", "  [b] "])
        return (choose(["", "\t", "\ufeff", "\u2003"]) + choose(keys) + choose(["", "[]", "", ""])
                + "=" + choose(values) + choose(["", " ", "; hi", "#xxx"]))

    for _ in range(count):
        yield choose(["\n", "\r", "\r\n"]).join(line() for _ in range(rng.randrange(2, 27)))


def documents():
    yield from command_inputs()
    yield from mixed_documents()
    for value in ("1e309", "-1e400", "1.7976931348623157e308", "1e99999999", "3e-324", "-1e-324"):
        yield f"tag='{value}'\n"
        yield f"tag='[[{value}],null,{value}]'\n"
        yield f"tag='{{\"x\":[{value}],\"y\":{value}}}'\n"
        yield f"'{value}'=as-key\n'[{value},1]'=as-array\n"
    yield from [
        "a[]=null\n[a]\n4=last\n2=filled", "a[]=x\n[a]\nlength=6\nlength=2",
        "a[]=x\n[a.1.0]\nk=v", "a[]=x\n[a.0.b]\nk=v", "a[]=x\n[a.4]\nfoo=bar",
        "a[]=true\n[a]\n3[]=z\n2=null\n3=last", "a=1\na[]=2\n[a]\n0=first\n1[]=two",
        "[x]\ny[]=one\n[x.y.z]\nk=v", "[a\\.b]\n[a.b]\n[a\\.b.z]\ny=z",
        "[a.b]\n[a\\.b]\n[a\\.b.z]\ny=z",
    ]
    tokens = [
        "", "false", '"true"', " null ", "  ", "escape\\", "x#y", "x;y", "x\\;y", "x\\#y",
        r"a\b", r"a\\b", r"a\\#b", "a=b=c", " [ok] ", "é", "🥕", "'a#b'", '"a;b"',
        '"\\t"', '"\\r\\n"', '"\\\\b"', "''", '"', "'", '"bad\\q"', "'true'", "'-2.3e-2'",
        "'[true,false,\"\",null,1]'", "'{\"x\":[true],\"y\":{\"z\":\"v\"}}'",
        "'[1,[2,3]]'", "'[-0,0.1,123456789123456789,5e-324]'", "'foo bar'",
        "' { \"a.b\" : true } '", '"\\u00e9"', "\u2002abc\u3000", "\ufeffa\t",
    ]
    for key, value in product(["key", "key[]", "'key'", "var?", "x=", "a.b", "子", '""', "30"], tokens):
        yield f"{key}={value}\n"
        yield f"z=first\r{key}=x\r\n{key}[]={value}\n{key}=last"
        yield f"[first]\nname=x\n[second]\nx=1\n[first]\n{key}={value}\n"
    for a, b in product([
        "a", "a.b", "a.b.c", r"a\.b", "a.c.d", ".a", "b.", "a..b", "0", "20", "01",
        "a.21", "a.1", "x", "その", "z#t", "'z#t'", "with space", "[m]", "a\\.b.x",
    ], repeat=2):
        yield f"[{a}]\n11=one\n3=two\nz=3\n[{b}]\ny=2\n[{a}]\nz=1\n"
        yield f"order=a\n[{a}]\n[{b}]\nname[]=first\nname=second\n"
    for value, eol in product(tokens, ["\n", "\r\n", "\r"]):
        yield eol.join(["", "  ; head", f"k={value}", "  # ignored", "k=q", "z", "  ", ""])
    yield from ["", "foo", "foo\nfoo", "1=one\n0=zero\n4294967294=end\n00=text",
                "[]\nk=v\n[.]\nq=z", "=no\n  =yes", "[a] tail\nk=v",
                "a=false\n[a]\nb=c", "a=0\n[a]\nb=c", "[a]\nb=x\n[a.b]\ny=z",
                "[a.b.c]\nk=v\n[a]\ny=z\n[a.b]\nu=v", "a.b=null\nx.y.z=null"]


def parent_documents():
    # ini/lib/ini.js first decodes the lines, then attaches dotted sections.
    bases = [
        ("a=null", "a"), ("a[]=null", "a.0"), ("a='[0,null]'", "a.1"),
        ("""a='{"x":null}'""", "a.x"), ("""a='{"x":[null]}'""", "a.x.0"),
        ("""a[]='{"x":null}'""", "a.0.x"), ("a.b=null", "a.b"),
        ("[a]\nx=null", "a.x"), ("[a]\ny[]=null", "a.y.0"),
        ("a[]=v\n[a]\nlength=3", "a.2"), ("a[]=v\n[a]\n2=null", "a.2"),
        ("a=null\n[a]", "a"), ("a=true", "a"), ("a=abc", "a"),
        ("a[]=null", "a.1"), ("a[]=null\n[a]\nlength=0", "a.0"),
        ("a[]=null\n[a.0]", "a.0"), ("a.b=null\n[a.b]", "a.b"),
    ]
    for (base, parent), child, tail in product(
            bases, ("x", "0", "01", "sub.key", ".deep", "", "人", r"x\.y", "a b", "a'b", "😀"),
            ("", "\n[z.other]\nk=true", "\n[a]\nx=null")):
        yield base + "\n[" + parent + "." + child + "]\ny=true" + tail + "\n"
    for value, child in product(("-1", "no", "0", "1.5", "3"), ("x", "x.y", "1", "子")):
        yield f"a=null\nb[]=1\n[a.{child}]\nx=true\n[b]\nlength={value}\n"
        yield f"a=null\nb[]=1\n[b]\nlength={value}\n[a.{child}]\nx=true\n"


def length_documents():
    settings = [
        "0", "1", "3", "true", "false", "null", "-0", "-1", "0b11", "0o4", "0x3", ".0", ".2",
        "  ", "1e-1", "1.0e0", "'[]'", "'[0]'", "'[1]'", "'[2]'", """'["3"]'""", "'[null]'", "'[false]'",
        "'[[],2]'", "'[2,1]'", "'[[[2]]]'", "'[{}]'", "'{}'", """'{"k":true}'""",
        """'{"toString":true}'""", """'[{"toString":"s"}]'""", """'[["0x3"]]'""",
        "Infinity", "+Infinity", "NaN", "x", "4294967296", "9e21", "-4294967296", "1e-200", "1.0000000000000001",
    ]
    for existing, spelling, value in product(("", "a[]=y\n", "a[]=y\na[]=z\n"),
                                             ("length", "length[]", "'length'", "length[][]"), settings):
        yield "a[]=x\n" + existing + "[a]\n" + spelling + "=" + value + "\n"
    for base, suffix in product(("a[]=one", "a='[0]'", "a='[]'", "a[]='{}'", "a[]=null"),
                                ("[a.length]", "[a.length.more]", "a.length=null", "[a]\nlength=2\n[a.length]")):
        yield base + "\n" + suffix + "\nkey=true\n"


def length_commands():
    forms = (
        "length[]='[]'", "length[]=false", "length[]='[2]'", "length[]=3", "length='[null]'",
        "length='[[[2]]]'", "length='[false]'", "length='[1,2]'", "length='[{}]'",
        """length='{"toString":2}'""", """length='[[{"toString":"s"}]]'""",
        "length=4294967296", "length=4.294967296e9", "length=0x100000000", "length=0",
        "length=1.0000000000000001", "length=3\n1=value\nlength[]=2", "[tag.length]\ny=2",
        "[tag.length.sub]\nx=a", "length[]=1\n[tag.length]\nv=x",
    )
    for form, path, args in product(forms, ("home/.npmrc", "project/.npmrc", "prefix/npmrc"), (
            ["config", "get", "tag"], ["config", "list", "--json"], ["config", "delete", "tag"],
            ["config", "set", "color=true"], ["prefix"])):
        yield Case(args, files={path: "tag[]=x\ntag[]=y\n[tag]\n" + form + "\n"})


def check_ini(npm, env, binary):
    check_values(npm, env, binary, "ini", list(documents()), r"""
const ini = require('ini')
console.log(JSON.stringify(inputs.map(text => {
  const parsed = ini.parse(text)
  const saved = ini.stringify(parsed).trim()
  return [JSON.stringify(parsed), saved ? saved + '\n' : '']
})))
""", deny_tcp=True)
    lengths = list(length_documents())
    if len(lengths) != 512:
        raise AssertionError("incomplete INI length coverage")
    check_values(npm, env, binary, "iniResult", [*parent_documents(), *lengths], r"""
const ini = require('ini')
console.log(JSON.stringify(inputs.map(text => {
  let parsed
  try {
    parsed = ini.parse(text)
  } catch (err) {
    if (!(err instanceof TypeError || err instanceof RangeError)) throw err
    return [false, err.message]
  }
  const saved = ini.stringify(parsed).trim()
  return [true, JSON.stringify(parsed), saved ? saved + '\n' : '']
})))
""", deny_tcp=True)


def null_parents():
    # workspaces/config/lib/index.js loadFile, config get/list/set and prefix.
    for key in ("tag", "before", "unknown", "workspaces", "color", "depth", "user-agent"):
        forms = [
            f"{key}=null\n[{key}.x]\na=b\n", f"{key}=null\n[{key}.x.y]\na=b\n",
            f"{key}=null\n[{key}]\na=b\n", f"{key}[]=null\n[{key}.0.deep]\nx=y\n",
            f"{key}[]=null\n[{key}.0.deep.a]\nx=y\n", f"{key}[]=null\n[{key}.0]\nx=y\n",
            f"""{key}='{{"x":null}}'\n[{key}.x.more]\na=b\n""",
            f"""{key}='{{"x":null}}'\n[{key}.x.more.deep]\na=b\n""",
            f"{key}[]=abc\n[{key}]\nlength=3\n[{key}.2.x]\ny=2\n",
            f"{key}=abc\n[{key}]\nx=y\n", f"{key}=abc\n[{key}.x]\ny=z\n",
        ]
        commands = (["config", "get", key], ["config", "list", "--json"], ["config", "set", "tag=next"], ["prefix"])
        for raw, args, path in product(forms, commands, ("home/.npmrc", "project/.npmrc", "prefix/npmrc")):
            yield Case(args, files={path: raw})
    paths = ("home/.npmrc", "project/.npmrc", "prefix/npmrc")
    for path, prior in product(paths, ("tag=null\n[tag.x]\ny=z\n", "a=null\n[a.b.c]\ny=z\n", "k[]=ok\n[k]\nlength=no\n")):
        for other in paths:
            if path != other:
                for args in (["config", "set", "fund=true"], ["config", "delete", "tag"], ["prefix", "--json"]):
                    yield Case(args, files={path: prior, other: "tag[]=null\n[tag.0.next]\na=true\n"})
    for home, project, global_file in product(
            ("tag=ok\n", "tag=null\n[tag.home]\ny=z\n", "x[]=a\n[x]\nlength=-1\n"),
            ("color=false\n", "a=null\n[a.project]\ny=z\n", "d=null\n[d.x.y]\nk=true\n"),
            ("depth=1\n", "p[]=null\n[p.0.global]\nv=2\n", "q=null\n[q.more.keys]\nk=1\n")):
        files = {"home/.npmrc": home, "project/.npmrc": project, "prefix/npmrc": global_file}
        for args in (["config", "list", "--json"], ["config", "set", "all=true"], ["config", "delete", "depth"]):
            yield Case(args, files=files)


def check_ini_limits(npm, binary, isolated_env):
    parents = list(null_parents())
    if len(parents) != 1059:
        raise AssertionError("incomplete config parent coverage")
    check_cases("Null INI parents and layer order", parents, npm, binary, isolated_env)
    check_cases("Array length conversions", list(length_commands()), npm, binary, isolated_env)
    # Small invalid array lengths are safe to compare against both implementations.
    cases = [
        Case(cmd, files={"home/.npmrc": "a[]=x\n[a]\nlength=" + length + "\n"})
        for cmd, length in product(["config set fund=false", "config get a", "config list --json"],
                                   ["-1", "no", "1.5"])
    ]
    check_cases("Invalid npmrc array lengths", cases, npm, binary, isolated_env)
    # vnpm-specific allocation boundary. Never attempt the large expansions in the oracle.
    expected = (1, b"", b"Exit prior to config file resolving\ncause\n"
                        b"npmrc array expansion exceeds the supported size\n")
    sources = ("project/.npmrc", "home/.npmrc", "global.npmrc")
    files = ("a[]=x\n[a.4294967294]\nx=1\n", "a[]=x\n[a]\n100002=extra\n",
             "a[]=x\n[a]\nlength=100002\n", "a[]=x\nb[]=y\n[a]\n60001=t\n[b]\n40002=u\n")
    for where, raw in product(sources, files):
        case = Case("config set fund=false", files={where: raw},
                    env={"npm_config_globalconfig": "{BASE}/global.npmrc"})
        with tempfile.TemporaryDirectory(dir=npm.parent) as work:
            root = Path(work)
            cwd, env = fixture(case, root, isolated_env)
            before = snapshot(root)
            result = subprocess.run(guard([], [binary, "config", "set", "fund=false"]),
                                    cwd=cwd, env=env, timeout=40, capture_output=True)
            actual = (result.returncode, result.stdout, result.stderr)
            after = snapshot(root)
            if actual != expected or before != after:
                raise AssertionError((case, expected, actual, before, after))
    print(f"npmrc sparse arrays: {len(sources) * len(files)} vnpm-only refusals without writes.")


def config_documents():
    # config.js get, set and delete, plus get.js which first validates files.
    for raw, cmd in product(command_inputs(), [
        "config get tag color ca", "config list --json", "config set fund=false",
        "config list", "get tag color ca", "config set tag=next", "config delete tag",
    ]):
        yield Case(cmd, files={"home/.npmrc": raw})
    keys = (
        "tag color ca description diff orgs message heading depth searchlimit all fund init-version "
        "save-prefix omit include name author scopes group tags strict-ssl access location pack-destination "
        "fetch-retries audit-level install-strategy keynames before init-author-url progress save searchopts "
        "init-license noproxy script-shell repository expect-results format-package-lock"
    ).split()
    for key in keys:
        for cmd in (f"config get {key}", "config list --json", "config set fund=false",
                    f"config delete {key}", f"get {key}"):
            yield Case(cmd, files={"home/.npmrc": f"[{key}]\nx=foo\n"})
    for raw, cmd in product(["a[]=one\n[a]\n4=x\n2=null\n", "a[]=x\n[a]\nlength=3\n"],
                            ["config set fund=false", "config get a", "config list --json"]):
        yield Case(cmd, files={"home/.npmrc": raw})


def scope_cases():
    # lib/npm.js #load and workspaces/config/lib/index.js set & save.
    values = [
        "plain", "@plain", "@", "@abc/foo", "${TEAM}", "${ALREADY}", "${NONE?}", "", "  a b  ",
        "'  v  '", "true", "false", "null", "'42'", "'0'", """'["a","b"]'""", "'[]'",
        """'{"name":"org"}'""", "'@a'", "@@x",
    ]
    env = {"TEAM": "team", "ALREADY": "@team", "OPT": "scope"}
    files = [f"scope={value}\n" for value in values] + [
        "scope=first\n[scope]\nx=y\n", "[scope]\nx=v\n", "scope[]=@a\nscope[]=b\n",
        "scope[]=${TEAM}\nscope[]=other\n", "${OPT}=mine\n", """scope='{"toString":"custom"}'\n""",
        "scope='false'\n", "scope= true\n", "scope=@already\n", "scope=${ALREADY}\n",
    ]
    for cmd, raw in product([
        "config get scope", "config list --json", "config set fund=false", "config delete fund",
        "config set scope=next", "config set fund=false --scope=cli",
    ], files):
        yield Case(cmd, files={"home/.npmrc": raw}, env=env)

    sources = ["prefix/npmrc", "home/.npmrc", "project/.npmrc"]
    for mask, location, mode in product(range(1, 8), ("user", "project", "global"), range(3)):
        settings = {path: f"tag=value{i}\nscope=src{i}\n" for i, path in enumerate(sources) if mask & (1 << i)}
        override = " --scope=cli" if mode == 2 else ""
        env = {"npm_config_scope": "fromenv"} if mode == 1 else {}
        for action in ("set fund=false", "delete tag", "set scope=replaced", "delete scope"):
            yield Case(f"config {action} --location={location}{override}", files=settings, env=env)


def location_cases():
    # workspaces/config/lib/definitions/definitions.js global & location.
    # lib/commands/config.js set, delete, get and save errors.
    targets = [
        "foo", "env", "cli", "default", "builtin", "project", "global", "user", "undefined", "null",
        "true", "false", "", "project/", "ENV", "0", "file", "unknown", '"global"', '" User "',
        "['a']", "'[]'", "'{}'",
    ]
    for target, cmd in product(targets, [
        "config set fund=false", "config delete fund", "config set unknown=z", "config get location",
        "get location", "config set fund=false --location=project", "config edit --editor=/bin/true",
        "config set tag=demo unknown=z", "config set fund=bad", "config set tag=demo fund=bad",
        "config set tag=demo --json",
    ]):
        yield Case(cmd, files={"home/.npmrc": f"location={target}\n"})

    # First assignment wins for a truthy global flag until global=false.
    # Make selection observable even for deletes and cross-source overrides.
    raw = [
        "", "location=global\n", "global=true\n", "location=project\n", "global=false\n",
        "global=true\nlocation=user\n", "location=global\nglobal=false\n",
    ]
    flags = [
        "", " --location=project", " --global", " --no-global", " --location=user --no-global",
        " --no-global --location=user", " --location=project --global", " --global --location=project",
        " --location=project --no-global", " --no-global --location=project",
    ]
    for source, args, action in product(raw, flags, ("set fund=false", "delete tag")):
        files = {"home/.npmrc": source + "tag=user\n", "prefix/npmrc": "tag=global\n",
                 "project/.npmrc": "tag=project\n"}
        yield Case(f"config {action}{args}", files=files)


def undefined_cases():
    # workspaces/config/lib/parse-field.js and test/lib/commands/config.js.
    keys = (
        "tag color all fund other tags group name ca access location before browser heading progress "
        "depth omit include audit-level searchlimit save-prefix loglevel description diff init-version "
        "init-author-url save searchopts scope pack-destination cidr cover"
    ).split()
    for key in keys:
        for cmd in (f"config get {key}", "config list --json", "config list", f"get {key}",
                    "config set tag=next"):
            yield Case(cmd, files={"home/.npmrc": f"{key}=undefined\n"})
            yield Case(cmd, env={"npm_config_" + key.replace("-", "_"): "undefined"})


def check_config_documents(npm, binary, isolated_env):
    check_cases("npmrc typed files", list(config_documents()), npm, binary, isolated_env)
    check_cases("Config scope ownership", list(scope_cases()), npm, binary, isolated_env)
    check_cases("Config write targets", list(location_cases()), npm, binary, isolated_env)
    check_cases("Config undefined values", list(undefined_cases()), npm, binary, isolated_env)
